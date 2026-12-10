# LLM Clipboard Patching System for VS Code

A lightweight, token-efficient patching utility for developers pair-programming with LLMs (Google AI Studio, ChatGPT, Claude, etc.) in **VS Code on Windows** (tested with Google AI Studio).

Instead of asking LLMs to regenerate whole files (which wastes output tokens and context) or manually hunting through lines to drop in snippets, this tool lets the LLM generate **Git-style SEARCH/REPLACE blocks**. With a single copy click and a shortcut (`Ctrl+Alt+V`), changes are applied directly to your local workspace files.

---

## ✨ Features

- **Token Efficient:** Models only generate the lines being changed plus 2–3 lines of context.
- **One-Click Workflow:** Copy the patch code block in your browser, switch to VS Code, press `Ctrl+Alt+V`.
- **Multi-File & Multi-Block:** Handles multiple modifications across different files in a single copy-paste action.
- **Create New files:** Creates files and missing paths before populating the files with code.
- **Delete code blocks:** Removes code by replacing searched code with nothing.
- **Zero Dependencies:** Pure PowerShell—no Python environments (`.venv`), global packages, or interpreter conflicts.
- **Safety First:** If a search block does not match or matches multiple locations ambiguously, the file is **not modified**, preventing partial corruption.
- **Git Friendly:** Preserves Unix line endings (`LF`) and UTF-8 encoding (without BOM) to prevent ghost diffs in Git.

---

## 📁 Repository Contents

| File | Destination | Description |
| :--- | :--- | :--- |
| `apply-code-change.ps1` | `.vscode/apply-code-change.ps1` | The PowerShell patch engine that reads the clipboard and updates workspace files. |
| `tasks.json` | `.vscode/tasks.json` | VS Code task configuration that executes the PowerShell patch script. |
| `apply-patch-llm-system-prompt.txt` | LLM System / handover Instructions | The prompt/instruction template telling the LLM how to format patch blocks. |

---

## 🚀 Setup & Installation

### Step 1: Copy Files into Workspace
1. Copy `apply-patch.ps1` and `tasks.json` into your project's `.vscode/` folder:

```text
your-project/
├── .vscode/
│   ├── apply-code-change.ps1
│   └── tasks.json
└── ...
```

### Step 2: Set Up the Keyboard Shortcut (Ctrl+Alt+V)
1. In VS Code, open the Command Palette (Ctrl+Shift+P).
2. Type and select: Preferences: Open Keyboard Shortcuts (JSON).
3. Add the following keybinding to your keybindings.json:
```JSON
[
  {
    "key": "ctrl+alt+v",
    "command": "workbench.action.tasks.runTask",
    "args": "Apply Patch from Clipboard"
  }
]
```

### Step 3: Configure Your LLM (Google AI Studio / Web UI)
Open your LLM interface (e.g., Google AI Studio).
Open the System Instructions panel.
Copy the entire contents of apply-patch-llm-system-prompt.txt and paste it into the system prompt area or in your input prompt.

### Step 4 (Optional): Enable Terminal Command (apply-code-change or patch)
1. If you also want to trigger patches by typing a command in your PowerShell terminal:
2. Open your PowerShell profile:
```PowerShell
function apply-code-change {
    $scriptPath = Join-Path (Get-Location) ".vscode/apply-code-changeh.ps1"
    if (Test-Path $scriptPath) {
        & $scriptPath
    } else {
        Write-Host "[ERROR] Could not find .vscode/apply-code-change.ps1 in current workspace." -ForegroundColor Red
    }
}
Set-Alias patch apply-code-change
```

3. Reload your profile (. $PROFILE). You can now type 'patch' or 'apply-code-change' in any terminal session.

### 🛠️ Everyday Workflow
1. Discuss Freely: Chat with the LLM about implementation details, design trade-offs, and alternative approaches.
2. Copy the Patch: When the LLM outputs the final change inside the ```patch card, click the Copy icon on that code block.
3. Apply: Switch to VS Code and press Ctrl+Alt+V.
4. Review: The terminal confirms which files were updated. Inspect the green/red changes in VS Code's Source Control view.
5. Commit: Test your changes locally, then stage and commit with Git when satisfied.

### 📋 Expected Patch Syntax
The LLM will structure patches using this format:
```TEXT
### FILE: path/to/file.ext
<<<<<<< SEARCH
// 2 to 3 lines of exact original context
code to change
=======
// 2 to 3 lines of exact context
replacement code
>>>>>>> REPLACE
```

#### Multi-File & Multi-Block Support
The script natively parses multiple files and multiple edits in one payload:
```text
### FILE: backend/services/parser.py
<<<<<<< SEARCH
def old_helper():
    pass
=======
def new_helper():
    return True
>>>>>>> REPLACE

### FILE: frontend/src/types.ts
<<<<<<< SEARCH
export interface User {
  id: string;
}
=======
export interface User {
  id: string;
  role: string;
}
>>>>>>> REPLACE
```

🔍 Troubleshooting & Safety Handling
| Console Message |	Cause |	Resolution |
| :--- | :--- | :--- |
| [ERROR] Target file not found	| The relative path after ### FILE: does not exist in the workspace. | Check that the path generated by the LLM matches your project directory structure. |
| [ERROR] SEARCH block not found | The code in SEARCH does not match the file verbatim (typo, outdated code, or whitespace mismatch). | Ensure you provided the current code to the LLM. Ask the model to re-generate the SEARCH block against your latest file content. |
| [ERROR] SEARCH block matched multiple locations | The code snippet appears more than once in the file. | Ask the LLM to include 2–3 more lines of surrounding context above and below the change to make it unique. |

Safe Failure Design: If any block fails to match, the script aborts modifications to that specific file immediately. Your files will never be left half-patched or corrupted.
