# Stream Deck XL: Claude, Antigravity, Grok and Azure

A layout for the 32-key Stream Deck XL (8 columns by 4 rows). It uses only the Stream Deck app's built-in **Website**, **Open**, **Multi Action**, **Text**, **Hotkey** and **Create Folder** actions. No plugin and no API key. It works on a Mac and on Windows.

Nothing here has been run on your Stream Deck yet. Check each key once after you build it.

## Files in this folder

| Mac | Windows | What it does |
| --- | --- | --- |
| `mac/focus.sh "App"` | `windows/focus.cmd "Title"` | Brings that app or window to the front. |
| `mac/claude-code.command` | `windows/claude-code.cmd` | Opens Claude Code in a terminal. |
| `mac/agy.command` | `windows/agy.cmd` | Opens the Antigravity CLI in a terminal. |

Move the files for your system to a folder you will keep, such as `~/bin` (Mac) or `%USERPROFILE%\bin` (Windows). Point the keys there. On a Mac, if a script will not run, make it executable with `chmod +x` on the file.

## Page 1: one row per AI

| Row | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Claude | Claude app | Claude web | Claude Code | Usage | Projects | Status | spare | Claude Tools (folder) |
| Antigravity | Antigravity app | agy CLI | spare | spare | spare | spare | spare | agy Tools (folder) |
| Grok | Grok web | Grok app | spare | spare | spare | spare | spare | Grok Tools (folder) |
| Azure | Portal | Cost analysis | Budgets | Resource groups | Cloud Shell | Subscriptions | Speech | Billing |

| Key | Action | Target |
| --- | --- | --- |
| Claude app | Open | Mac: `/Applications/Claude.app`. Windows: the Claude app from the Start menu. |
| Claude web | Website | `https://claude.ai/new` |
| Claude Code | Open | `claude-code.command` (Mac) or `claude-code.cmd` (Windows) |
| Usage | Website | `https://claude.ai/settings/usage` |
| Projects | Website | `https://claude.ai/projects` |
| Status | Website | `https://status.claude.com` |
| Antigravity app | Open | Mac: `/Applications/Antigravity.app`. Windows: the Antigravity app. |
| agy CLI | Open | `agy.command` (Mac) or `agy.cmd` (Windows) |
| Grok web | Website | `https://grok.com` |
| Grok app | Open | The Grok app, if you use one. Leave the key spare if you do not. |
| Portal | Website | `https://portal.azure.com` |
| Cost analysis | Website | `https://portal.azure.com/#view/Microsoft_Azure_CostManagement/Menu/~/costanalysis` |
| Budgets | Website | `https://portal.azure.com/#view/Microsoft_Azure_CostManagement/Menu/~/budgets` |
| Resource groups | Website | `https://portal.azure.com/#view/HubsExtension/BrowseResourceGroups` |
| Cloud Shell | Website | `https://shell.azure.com` |
| Subscriptions | Website | `https://portal.azure.com/#view/Microsoft_Azure_Billing/SubscriptionsBladeV2` |
| Speech | Website | `https://portal.azure.com/#view/Microsoft_Azure_ProjectOxford/CognitiveServicesHub/~/SpeechServices` |
| Billing | Website | `https://portal.azure.com/#view/Microsoft_Azure_GTM/ModernBillingMenuBlade/~/Overview` |

The Azure links are the portal's usual paths. If one opens the portal home instead, open the page by hand and paste its address into that key.

## Build it (about 10 minutes)

1. In the Stream Deck app, add a profile for **Stream Deck XL** named `AI + Azure`.
2. Drag **Website** (System section) onto each Website key, paste the address, set a short title.
3. Drag **Open** onto each app or script key and pick the file.
4. Put a **Create Folder** action on the last key of each AI row for its tools (next section).

## Tool folders: commands for the chat that is already open

Each folder is its own 8 by 4 page, and key 1 is Back. A tool key is a **Multi Action** with three steps:

1. **Open** the AI's app, or run `focus.sh` / `focus.cmd`, so its window is in front.
2. **Delay** of 0.4 seconds, so the window is ready before the keys arrive.
3. **Text** (with Return at the end) or **Hotkey**, which types into the window that is in front.

Keep the delay. Without it the first characters can land in the old window.

| Folder | Key | Step 3 |
| --- | --- | --- |
| Claude Tools, terminal | Compact | Text `/compact` + Return |
| | Clear | Text `/clear` + Return |
| | Model | Text `/model` + Return |
| | Resume | Text `/resume` + Return |
| | Usage | Text `/usage` + Return |
| | Init | Text `/init` + Return |
| | Review | Text `/code-review` + Return |
| Claude Tools, app or web | New chat | Hotkey: Cmd+Shift+O (Mac), Ctrl+Shift+O (Windows). Check this in the app. |
| | Summarize | Text "Summarize this chat in 5 bullets." + Return |
| | Next step | Text "What is the next step? One line." + Return |
| | Shorter | Text "Say that again in half the words." + Return |
| agy Tools | your keys | Run `agy`, type `/help`, and add the commands you want. |
| Grok Tools | Summarize, Next step, Shorter | The same three prompts as above. |
| Azure Tools | Account, Usage, Groups | In Cloud Shell: Text `az account show`, `az consumption usage list --top 5`, `az group list -o table`, each + Return. |

What to focus for each folder:

| Folder | Focus |
| --- | --- |
| Claude Tools, terminal keys | Your terminal (Terminal on a Mac; the console window on Windows) |
| Claude Tools, chat keys | The Claude app |
| agy Tools | Your terminal, or the Antigravity app for its own chat |
| Grok Tools | Your browser with the Grok tab, or the Grok app |
| Azure Tools | Your browser with Cloud Shell |

## Limits

- A key focuses an app, not a tab. For Grok on the web and Cloud Shell, the right tab must already be the active one, or give each its own browser window.
- With several terminal windows open, the text goes to the last one you used.
- Slash commands work only in the terminal sessions (Claude Code, agy), not in the Claude app or a web chat.
- Text keys type into whatever is in front. Keep delete, push and anything that skips permissions off the keys.
- On Windows, `focus.cmd` matches part of a window's title and may flash a console for a moment.
- Use square or rounded-square key icons, not pills or capsules, and one colour per row.
