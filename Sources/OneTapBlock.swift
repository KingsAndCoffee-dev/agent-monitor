import WebKit

/// Stops Google's automatic "One Tap" prompt in the sign-in windows. The GSI
/// script and the official button stay: only the prompt is targeted. When an
/// address is not clearly One Tap, leave it out and rely on the page script.
enum OneTapBlock {
    static let ruleListID = "local.agentmonitor.onetap"

    /// WebKit content rules. Their regular expressions have no "|", so one rule
    /// per form. Left open on purpose: /gsi/client, /gsi/button, /o/oauth2,
    /// ServiceLogin and AccountChooser.
    static let ruleListJSON = #"""
    [
      {"trigger": {"url-filter": "^https://accounts\\.google\\.com/gsi/iframe/"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https://accounts\\.google\\.com/gsi/iframe\\?"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https://accounts\\.google\\.com/gsi/iframe$"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^https://smartlock\\.google\\.com/iframe/"}, "action": {"type": "block"}}
    ]
    """#

    /// Runs in the page's own world at document start. `initialize` and
    /// `renderButton` are not touched.
    static let script = #"""
    (() => {
      const quiet = () => {
        const id = window.google && window.google.accounts && window.google.accounts.id;
        if (id && typeof id.prompt === 'function' && !id.prompt.__amQuiet) {
          const noop = function () {};
          noop.__amQuiet = true;
          try { id.prompt = noop; } catch (e) {}
        }
      };
      // The library loads whenever the page likes. Defining window.google ahead
      // of it would break it, so look for it instead.
      document.addEventListener('load', quiet, true);
      const timer = setInterval(quiet, 50);
      setTimeout(() => { clearInterval(timer); setInterval(quiet, 1000); }, 20000);

      const hide = () => {
        const root = document.head || document.documentElement;
        if (!root) return false;
        const style = document.createElement('style');
        style.textContent = '#credential_picker_container, #credential_picker_iframe,'
          + ' iframe[src*="accounts.google.com/gsi/iframe"], iframe[src*="smartlock.google.com/iframe"]'
          + ' { display: none !important; }';
        root.appendChild(style);
        return true;
      };
      if (!hide()) document.addEventListener('DOMContentLoaded', hide, { once: true });
    })();
    """#

    /// The same patterns as the rule list, for the self-test.
    static func blocks(_ url: URL) -> Bool {
        let rules = (try? JSONSerialization.jsonObject(with: Data(ruleListJSON.utf8))) as? [[String: Any]] ?? []
        return rules.contains { rule in
            guard let filter = (rule["trigger"] as? [String: Any])?["url-filter"] as? String else { return false }
            return url.absoluteString.range(of: filter, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// Adds the script now and the rule list once compiled, then calls `done`.
    /// Popups share the controller, so they get both.
    @MainActor
    static func install(in controller: WKUserContentController, done: @escaping @MainActor () -> Void) {
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        guard let store = WKContentRuleListStore.default() else { return done() }
        store.compileContentRuleList(forIdentifier: ruleListID,
                                     encodedContentRuleList: ruleListJSON) { list, error in
            Task { @MainActor in
                if let list {
                    controller.add(list)
                } else {
                    let code = (error as NSError?)?.code ?? 0
                    ErrorLog.shared.log("one-tap", "content rule list did not compile (\(code))")
                }
                done()
            }
        }
    }
}
