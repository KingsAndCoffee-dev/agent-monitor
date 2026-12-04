import AppKit
import WebKit

/// The login form a page is showing now.
struct LoginForm: Equatable {
    var host: String
    var hasPassword: Bool
    var hasUsername: Bool
    var fixedUsername: String   // the account a password-only step is for, else ""
}

/// Password save and fill for the sign-in windows. The page script runs in its
/// own content world, so page scripts can neither call it nor post to it.
/// Credentials go to the Keychain and nowhere else: nothing here is logged.
@MainActor
final class LoginAutofill: NSObject {
    static let handlerName = "amLogin"

    /// The only hosts a password is saved or filled for.
    nonisolated static let allowedHosts: Set<String> = ["claude.ai", "accounts.google.com", "google.com"]

    nonisolated static func allows(scheme: String, host: String, port: Int) -> Bool {
        scheme == "https" && (port == 0 || port == 443) && allowedHosts.contains(host)
    }

    /// Where the save sheet is shown.
    var sheetWindow: () -> NSWindow? = { nil }
    var onForm: (WKWebView, LoginForm) -> Void = { _, _ in }
    var onPromptDone: () -> Void = {}
    var isPrompting: Bool { alert != nil }

    private var alert: NSAlert?
    /// The name from an earlier "email first" step, in memory only.
    private var typedUsername: [String: String] = [:]

    func install(in controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: .defaultClient))
        controller.add(WeakHandler(self), contentWorld: .defaultClient, name: Self.handlerName)
    }

    func uninstall(from controller: WKUserContentController) {
        controller.removeScriptMessageHandler(forName: Self.handlerName, contentWorld: .defaultClient)
        typedUsername = [:]
    }

    /// For pages that finish rendering without a change the script noticed.
    func rescan(_ webView: WKWebView) {
        webView.evaluateJavaScript("window.__amScan && window.__amScan(true)", in: nil, in: .defaultClient)
    }

    /// Dismisses an open save sheet without saving.
    func cancel() {
        guard let sheet = alert?.window, let parent = sheet.sheetParent else { return }
        parent.endSheet(sheet, returnCode: .cancel)
    }

    /// Saved accounts that fit this form.
    func accounts(for form: LoginForm) -> [String] {
        guard form.hasPassword || form.hasUsername, Self.allowedHosts.contains(form.host) else { return [] }
        let saved = KeychainLogin.accounts(server: form.host)
        guard !form.fixedUsername.isEmpty else { return saved }
        // Never offer one account's password on another account's password step.
        return saved.filter { $0.caseInsensitiveCompare(form.fixedUsername) == .orderedSame }
    }

    /// Call only from a user's click.
    func fill(_ account: String, form: LoginForm, in webView: WKWebView) {
        var password = ""
        if form.hasPassword {
            // macOS may ask the user to allow this read.
            guard let saved = KeychainLogin.load(server: form.host, account: account) else {
                ErrorLog.shared.log("autofill", "could not read the saved password from the Keychain")
                return
            }
            password = saved
        }
        // Arguments are passed as values, never spliced into the source.
        webView.callAsyncJavaScript(
            "const done = window.__amFill ? window.__amFill(host, username, password) : false;"
                + "username = null; password = null; return done;",
            arguments: ["host": form.host, "username": account, "password": password],
            in: nil, in: .defaultClient) { _ in }
    }

    // MARK: Messages from the page script

    fileprivate func receive(_ message: WKScriptMessage) {
        // The host comes from WebKit's record of the frame, not from the message.
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame,
              Self.allows(scheme: origin.protocol, host: origin.host, port: origin.port),
              let webView = message.webView,
              let body = message.body as? [String: Any],
              let kind = body["kind"] as? String else { return }
        let host = origin.host
        let username = String((body["username"] as? String ?? "").prefix(320))

        switch kind {
        case "form":
            onForm(webView, LoginForm(host: host,
                                      hasPassword: body["hasPassword"] as? Bool ?? false,
                                      hasUsername: body["hasUsername"] as? Bool ?? false,
                                      fixedUsername: username))
        case "user":
            typedUsername[host] = username
        case "submit":
            let account = username.isEmpty ? typedUsername[host] ?? "" : username
            guard let password = body["password"] as? String, !password.isEmpty, password.utf8.count <= 4096,
                  !account.isEmpty else { return }
            offerToSave(host: host, account: account, password: password, from: webView)
        default:
            break
        }
    }

    private func offerToSave(host: String, account: String, password: String, from webView: WKWebView) {
        guard alert == nil, let window = sheetWindow() else { return }
        let known = KeychainLogin.accounts(server: host).contains(account)
        if known && KeychainLogin.load(server: host, account: account) == password { return }

        let alert = NSAlert()
        alert.messageText = "Save password for \(host)?"
        alert.informativeText = (known ? "This replaces the saved password for \(account)."
                                       : "Account: \(account)")
            + "\nIt is stored only in your macOS Keychain. If the sign-in then fails, you can save again."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Not Now")
        self.alert = alert
        // The sign-in window outlives popups, which can close themselves.
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn {
                let status = KeychainLogin.save(server: host, account: account, password: password)
                if status != errSecSuccess {
                    ErrorLog.shared.log("autofill", "Keychain save failed (status \(status))")
                }
            }
            guard let self else { return }
            self.alert = nil
            self.rescan(webView)
            self.onPromptDone()
        }
    }

    /// WKUserContentController keeps a strong reference to its handlers.
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: LoginAutofill?
        init(_ target: LoginAutofill) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.receive(message)
        }
    }

    // MARK: Page script

    nonisolated static let script = #"""
    (() => {
      if (window.__amScan) return;
      const post = m => { try { window.webkit.messageHandlers.amLogin.postMessage(m); } catch (e) {} };
      const knownPasswords = new WeakSet();    // stays known after "show password"
      const attr = (el, name) => (el.getAttribute(name) || '').toLowerCase();

      const visible = el => !el.disabled && el.getClientRects().length > 0
        && getComputedStyle(el).visibility !== 'hidden' && attr(el, 'aria-hidden') !== 'true';

      const loginPassword = () => {
        const found = Array.from(document.querySelectorAll('input')).filter(i => {
          if (i.type === 'password') knownPasswords.add(i);
          return knownPasswords.has(i) && i.name !== 'hiddenPassword' && visible(i);
        });
        // Two or more means sign-up or change-password.
        if (found.length !== 1 || /new-password|one-time-code/.test(attr(found[0], 'autocomplete'))) return null;
        return found[0];
      };

      const usernameField = password => {
        // Without a password field, only a sign-in page counts.
        if (!password && location.hostname !== 'accounts.google.com'
            && !/log-?in|sign-?in/i.test(location.pathname)) return null;
        const found = Array.from(document.querySelectorAll('input')).filter(i =>
          ['text', 'email', 'tel'].includes(i.type) && !i.readOnly && i.tabIndex >= 0 && visible(i)
          && !/one-time-code/.test(attr(i, 'autocomplete'))
          && (i.type === 'email' || /username|email/.test(attr(i, 'autocomplete'))
              || /identifier|e-?mail|user|login/i.test((i.name || '') + ' ' + (i.id || ''))));
        return found.find(i => password && password.form && i.form === password.form) || found[0] || null;
      };

      // The name a password-only step belongs to.
      const shownUsername = () => {
        const input = document.querySelector(
          'input[name="identifier"], #hiddenEmail, input[type="email"], input[autocomplete~="username"]');
        if (input && input.value) return input.value.trim();
        const tag = document.querySelector('[data-email], [data-profile-identifier]');
        if (!tag) return '';
        const text = (tag.getAttribute('data-email') || tag.textContent || '').trim();
        return /^[^\s@]+@[^\s@]+$/.test(text) ? text : '';
      };

      let last = '';
      const scan = force => {
        const password = loginPassword();
        const user = usernameField(password);
        // Only fill in what the page left out, for password managers.
        if (user && !user.hasAttribute('autocomplete')) user.setAttribute('autocomplete', 'username');
        if (password && !password.hasAttribute('autocomplete')) password.setAttribute('autocomplete', 'current-password');
        const state = { kind: 'form', hasPassword: !!password, hasUsername: !!user,
                        username: password && !user ? shownUsername() : '' };
        const key = location.pathname + JSON.stringify(state);
        if (force || key !== last) { last = key; post(state); }
      };

      let sentAt = 0;
      const submitted = () => {
        if (Date.now() - sentAt < 1000) return;
        const password = loginPassword();
        const user = usernameField(password);
        if (password && password.value) {
          sentAt = Date.now();
          post({ kind: 'submit', username: user ? user.value.trim() : shownUsername(), password: password.value });
        } else if (!password && user && user.value) {
          sentAt = Date.now();
          post({ kind: 'user', username: user.value.trim() });
        }
      };

      // Only real user input counts, not events a page script makes up.
      let gestureAt = 0;
      document.addEventListener('click', e => {
        if (!e.isTrusted || !(e.target instanceof Element)) return;
        gestureAt = Date.now();
        const next = e.target.closest('#identifierNext, #passwordNext');
        const button = e.target.closest('button, input[type="submit"], [role="button"]');
        if (next || (button && ((button.type === 'submit' && button.closest('form'))
            || /^\s*(next|continue|sign ?in|log ?in|submit|verify)\s*$/i.test(button.textContent || button.value || '')))) {
          submitted();
        }
      }, true);
      document.addEventListener('keydown', e => {
        if (!e.isTrusted || e.key !== 'Enter' || !(e.target instanceof HTMLInputElement)) return;
        gestureAt = Date.now();
        submitted();
      }, true);
      document.addEventListener('submit', e => {
        if (e.isTrusted && Date.now() - gestureAt < 2000) submitted();
      }, true);

      window.__amFill = (host, username, password) => {
        if (location.protocol !== 'https:' || location.hostname !== host) return false;
        const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
        const set = (el, value) => {
          el.focus();
          setter.call(el, value);
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        };
        const field = loginPassword();
        const user = usernameField(field);
        if (user && username) set(user, username);
        if (field && password) set(field, password);
        username = null;
        password = null;
        return !!(user || field);
      };

      window.__amScan = scan;
      let timer = 0;
      new MutationObserver(() => {
        if (!timer) timer = setTimeout(() => { timer = 0; scan(false); }, 300);
      }).observe(document.documentElement, { childList: true, subtree: true, attributes: true,
          attributeFilter: ['class', 'style', 'hidden', 'type', 'aria-hidden', 'disabled'] });
      scan(false);
    })();
    """#
}
