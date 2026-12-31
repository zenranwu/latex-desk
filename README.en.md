<p align="center">
  <img src="docs/images/icon.png" width="104" alt="">
</p>
<h1 align="center">LaTeX Desk</h1>
<p align="center">
  <strong>Write LaTeX on your Mac, with the PDF and your AI assistant in view.</strong><br>
  Local library · Autosave · Version history · Built-in AI assistant · MCP server
</p>
<p align="center">
  <a href="https://gewu-insight.com/latexdesk/?lang=en"><strong>LaTeX Desk website ↗</strong></a>　·　<a href="README.md">简体中文</a>　·　<strong>English</strong>
</p>
<p align="center">
  <a href="https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/LaTeX-Desk-0.6.8-arm64.dmg"><strong>↓ Download for Mac 0.6.8</strong></a>　·
  <a href="https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/LaTeX-Desk-Examples-0.6.8.zip">Example projects</a>　·
  <a href="https://github.com/zenranwu/latex-desk/releases/tag/v0.6.8">Release notes</a>　·
  <a href="https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/SHA256SUMS.txt">SHA-256</a>
</p>
<p align="center">
  Apple Silicon　·　macOS 12+　·　MacTeX　·　Node.js 22+
</p>

![The Cavity optics project with its source and compiled transmission plot side by side.](docs/images/writing.png)

<p align="center">
  <a href="https://gewu-insight.com/latexdesk/?lang=en#example">Interactive demo</a>　·
  <a href="https://gewu-insight.com/latexdesk/guide-en.html">Illustrated user guide</a>　·
  <a href="examples/README.md">Example walkthroughs (中文)</a>
</p>

## Two ways to work with AI

| Where you work | How to get started |
| --- | --- |
| [In the editor with the built-in assistant](https://gewu-insight.com/latexdesk/?lang=en#ai) | Click **AI** and choose Codex or a compatible API. Polish a selection or ask about the whole project. By default, **Review** lets you check proposed edits together before applying them and recompiling. No MCP setup is needed. |
| [In an external chat via MCP](https://gewu-insight.com/latexdesk/?lang=en#mcp) | Click **Connect Codex** on Home and enable **MCP** for the manuscript. External clients can read and edit shared source, compile it and check PDF text. These edits bypass **Review**, so only grant access to trusted clients. |

## Open your first manuscript

You’ll need an **Apple Silicon Mac running macOS 12 or later**, the full [MacTeX](https://tug.org/mactex/) distribution and [Node.js 22 or later](https://nodejs.org/). The native Mac editor lets you write, compile and browse version history offline. AI is optional.

1. Open the [0.6.8 disk image](https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/LaTeX-Desk-0.6.8-arm64.dmg) and drag **LaTeX Desk** into **Applications**. If you’re upgrading, save your work and quit the old version first. Allow access to **Documents** when prompted to use the default library.
2. On the Home screen, click **Import ZIP** and select the [example projects](https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/LaTeX-Desk-Examples-0.6.8.zip). Leave the archive zipped. For an existing project, click **Open .tex…** and choose its main file.
3. Open `main.tex` in **Cavity optics**. Check the source before trusting the project. Edit a figure caption and pause for about a second to autosave. Press **⌘S** to compile. When you see **PDF up to date**, double-click the caption in the PDF to jump back to its source.

The [three example walkthroughs](examples/README.md) and the illustrated **Help → User Guide** are in Chinese. Press **⌘F** in the guide to find a button by its English name.

<details>
<summary>Verify the download, check dependencies or use VS Code</summary>

LaTeX Desk uses an ad hoc signature and hasn’t been notarized by Apple. Download the DMG, example ZIP and [SHA256SUMS.txt](https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/SHA256SUMS.txt) into the same folder. Run `shasum -a 256 -c SHA256SUMS.txt` there to verify both downloads.

LaTeX Desk looks for Node.js at `/opt/homebrew/bin/node` and `/usr/local/bin/node`. It can also use the Node runtime from an existing VS Code installation in the background. The download excludes MacTeX, Node.js and VS Code.

The native editor supports UTF-8 LaTeX and BibTeX source files up to 2 MB each. For projects that depend on LaTeX Workshop, install [VS Code](https://code.visualstudio.com/docs/setup/mac) 1.114 or later and choose **File → Open next project in VS Code**. This applies to the next project you open. MCP sharing is available only in the native editor.

</details>

## Find and organize manuscripts in your local library

**All projects** lists manuscripts across all folders. Press **⌘F** to search by title, tag or filename, then click a title to open it. Star a paper to keep it in **Favorites**. Switch to **Library root** to browse and organize folders on disk.

Press **⌘0** to return Home and open another manuscript. Each tab keeps its own cursor and PDF position. Click **×** to close any manuscript, including the last one. Clicking the Dock icon takes you back to the page you left.

<p align="center">
  <img src="docs/images/library-all.png" width="49%" alt="All projects lists manuscripts from every folder in one table.">
  <img src="docs/images/library.png" width="49%" alt="Library root shows subfolders above the manuscripts at this level.">
</p>

| Task | How to do it |
| --- | --- |
| Import from Overleaf | Download the source and click **Import ZIP** in the destination folder. Select a single project, several ZIPs or a bulk export. If a name is taken, the app creates a separate folder. |
| Name each manuscript | Right-click a row and choose **Rename Manuscript…**. The tab shows the new title. Check **Apply to all** to name every manuscript in the same folder. Filenames and LaTeX references stay intact. |
| Rename a folder on disk | Right-click a folder in the sidebar or list and choose **Rename Folder…**. LaTeX Desk saves and closes affected tabs. Projects inside keep their history, custom titles and MCP permissions. To rename a project’s own folder, use the same command on its manuscript row. |
| Check when you last edited | **Last modified** shows minutes, hours or days for the past week. Hover for the exact time. |
| Bring an existing project into the library | Right-click it in **Recent…** or choose **Add to Library…** in the editor. Check the path before confirming. This moves the **entire project folder**. Simply opening an external file leaves it in place. |
| Browse folders | Choose **Folders → Library root**. Subfolders appear first, followed by manuscripts at the current level. Use the arrow beside the heading to go up. **⌘F** searches the current folder and its descendants. |
| Move a project | Drag a manuscript onto a folder in the list or sidebar, or onto **Library root** to move it to the top level. Check the destination before confirming. A paper and supplement that share a folder move together. |
| Reorder the sidebar | Drag folders at the same level or move tags up and down. The app saves the order and reflects it in the folder list. |
| Create and organize projects | Click **+** beside **Folders** to create a folder or **New project** to start writing. Right-click a manuscript to move, copy, tag or trash its project. Copies have independent history and permissions. Restoring a project from **Trash** leaves MCP sharing off. |
| Manage files inside a project | Press **⇧⌘B** for **Project Files** to create files and subfolders or to copy and paste files. |
| Move the library | The default is `~/Documents/LaTeX Projects`. Changing it in **Settings** moves the whole library, including subfolders and Trash. The destination must be on the same volume for both project and library moves. |

## Return to your place after checking a figure

> PDF navigation history is available in 0.6.8 build 26 on `main`. The 0.6.8 download above is build 23.

Click a link to a figure, equation or citation in the PDF. Press <kbd>⌘[</kbd> to return to the same spot on the page at your previous zoom level, or <kbd>⌘]</kbd> to go forward again. You can also choose **Back in PDF** or **Forward in PDF** from the **Manuscript** menu.

These shortcuts work only when the PDF has focus. Each tab keeps its own history, so you can retrace several jumps one at a time. Scrolling adds no entries. When a new build replaces the PDF, the preview keeps your reading position and clears the old history.

## Revise your manuscript with the built-in AI assistant

Click **AI** or press **⌥⌘A**. Keep writing on the left while you check the PDF above the chat on the right. Drag the horizontal divider to resize the panes. You can still turn pages, zoom and double-click the PDF to find the source. Click **AI** again to give the PDF the full right column.

![An equation in the editor, its typeset form in the PDF and an explanation in a sample conversation.](docs/images/writing-split.png)

### Revise a sentence or several paragraphs

> These selection controls are available from 0.6.8 build 25 onward. In build 23, **Translate** always targets English and you open **Changes** manually.

With chat open, select a sentence or several consecutive paragraphs in the editor. Four actions appear above the message box. Even in **Project** mode, they send only the selection and the editing instructions. The first three send immediately. **Custom…** waits for your instructions.

| Action | What it does |
| --- | --- |
| **Polish** | Refines the wording in the original language while preserving meaning. |
| **Shorten** | Aims to cut the prose by 25–35% while retaining scientific details. The preview shows the character counts before and after. |
| **Translate** | Translates English into Simplified Chinese and other languages into academic English. The chat shows the target language. |
| **Custom…** | Enter instructions under **Custom edit** and press Return to send. Press Esc or click **Cancel** to return to your previous chat draft. |

<p align="center">
  <img src="docs/images/quick-edit.png" width="48%" alt="Four quick actions appear above the message box when you select text.">
  <img src="docs/images/custom-edit.png" width="48%" alt="Custom edit shows a separate prompt and a Cancel button.">
</p>

Suggestions open in **Changes** with deletions struck through in red and additions highlighted in green. Switch to **Suggestion** to edit the wording, then return to **Changes** to review it. Click **Apply** to replace and save the selection or **Discard** to keep your original.

<p align="center">
  <img src="docs/images/selection-review.png" width="540" alt="Review changes across two paragraphs before applying a suggestion.">
</p>

### Choose a model, dictate a message or resume a task

<p align="center">
  <img src="docs/images/chat-models.png" width="47%" alt="The chat controls show the model, reasoning effort, microphone and enabled Multi-agent option.">
  <img src="docs/images/chat-continue.png" width="47%" alt="The chat retains reading progress and offers Continue after an interruption.">
</p>

- **Model and reasoning effort.** With OpenAI API, click the model name below the message box to load the list. Changing models starts a new conversation in this tab and keeps your draft. With Custom API or a supported OpenAI reasoning model, click **Default** to choose an effort level for this tab. If the service rejects a level, return to **Default** to omit the setting.
- **Dictation.** Allow microphone access on first use. Click the microphone and leave the language on **Auto** to mix English and Mandarin in one sentence. The waveform follows your voice. The green preview updates as you speak and keeps completed phrases when you pause. Scroll up to review earlier text. Click the red stop button to add the transcript to your draft, click the microphone to continue or press **Esc** to cancel the current recording. Audio stays on your Mac. Review the draft before sending.
- **Pause and continue.** The assistant reuses earlier excerpts and can read up to six relevant files at a time. The status line shows the step, request phase and elapsed time. There’s no fixed 150-second cutoff. Pause while waiting, or click **Continue** after a lost connection, service timeout or unreadable reply. Retrying the interrupted step may use more credits. Completed writes and builds stay intact. Closing the tab or quitting the app clears task progress.

<p align="center">
  <img src="docs/images/chat-dictation.png" width="610" alt="Offline dictation with an English term inside a Mandarin instruction, a live waveform and controls to cancel or stop.">
</p>

### Check a paper and its supplement with multiple agents

Choose **OpenAI API → gpt-6.3-astra → Project**. Click **Multi-agent** or the two-person icon in a narrow window. It’s off by default and turns green when enabled. Try this request.

> Check variable names and units in the paper and supplement separately. Combine the findings into one table with the filename, original text and suggested change. Wait for my approval before editing.

**Max** sets reasoning effort. The separate **Multi-agent** switch enables the [OpenAI Responses multi-agent beta](https://developers.openai.com/api/docs/guides/responses-multi-agent). The main agent can assign work to as many as three other agents at once. LaTeX Desk acts only on the main agent’s final answer. Keep **Review** on to approve changes before writing. Selection edits always use one agent. Availability depends on your API project, and extra agents may increase costs.

### Revise the abstract and conclusion together

Open **Revision practice**. Leave the source unselected and send this request in **Project** chat.

> Replace “maximum” in the abstract and “signal” in the conclusion with “transmission peak”. Make only those two changes. Preserve the equations and all other sentences.

![One preview shows changes to main.tex and chapter.tex. Red marks deletions and green marks additions.](docs/images/project-chat.png)

The default **Review** mode groups changes across files. Click **Apply all** to write them, rebuild the main manuscript and check the log and extractable PDF text. Check figures and page breaks visually. Click **Discard** to reject the batch, or use the undo button at the top of chat to reverse the last project edit.

<details>
<summary>Choose a provider, control project access and enable automatic edits</summary>

Choose a provider in **Settings → AI Writing…** or at the top of chat. The screenshots use sample responses. Your model’s wording will vary.

| Provider | Setup |
| --- | --- |
| **Codex** (default) | Install Codex locally and [sign in with ChatGPT](https://developers.openai.com/codex/auth). This uses your Codex allowance without an API key. |
| **OpenAI API** | Enter a key, click **Models… → Choose…**, select a model that supports Responses and save. With a saved key, the model list loads automatically when you open these settings. Listing models sends no manuscript text. OpenAI bills API use separately. |
| **DeepSeek** | Enter the provider’s key and model name. The app calls the service directly. |
| **Custom API** | Enter a trusted endpoint, protocol, model name and any required key. Choose Chat Completions, Responses or Anthropic Messages. Click **Models…** if the service can list models. |

- API providers work independently of Codex and MCP. The app stores keys in macOS Keychain. A single project task may make multiple requests. Usage and cost depend on your provider.
- Opening chat sends no manuscript content. Selection actions send only the instruction and selection. For project chat, approve access for each combination of project, provider and model. Requests can include relative filenames, source and text files, build diagnostics and PDF text as needed. Use **… → Forget Project Access** to revoke permission.
- **Automatic** lets the assistant write and compile project edits directly. Selection suggestions still require **Apply**. Assistant builds disable project scripts and shell escape. If your project uses custom build steps, press **⌘S** to check it with your usual build.

</details>

## See what changed between versions

Click **History** and select a timestamp on the right. On the left, additions and deletions show what changed since the previous version. Use the up and down arrows to jump between edits or **Compare…** to choose another version. Use **Label…** to mark a submission and find it later under **Labels**.

![History groups versions by date, marks changes within lines and lets you jump between edits.](docs/images/history.png)

Expand a group of consecutive autosaves to see individual saves. **Restore file…** restores only the current file. Press **⌘Z** to undo the restore or **⌘S** to update the PDF. History stays on your Mac and excludes images and other binaries. Keep a separate project backup.

## Work from an external Codex conversation via MCP

LaTeX Desk includes a local [MCP server](https://gewu-insight.com/latexdesk/guide-en.html#mcp). An existing Codex conversation can work directly with manuscripts you have open and shared in the editor.

1. Launch LaTeX Desk from **Applications**. Click **Connect Codex** at the bottom left of Home to register the connection.
2. Open your manuscript and switch on **MCP** at the bottom right. If several manuscripts are open, press **⇧⌘C** and paste the current manuscript’s identifier into Codex.
3. Try asking “Check the citations in this manuscript, compile it and tell me whether the PDF still contains unresolved references.” After moving a project, right-click it in the library and choose **Copy Location for AI** to share the old and new paths with the conversation.

> **Share only with trusted clients.** Clients that can connect under your macOS account can read unsaved text in shared manuscripts, edit saved source files, compile and read PDF text. External edits bypass the built-in **Review** step. Closing a tab stops access. The app remembers permission when you reopen the manuscript. Switch to **MCP Off** to revoke it.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Save and build / Start or stop a build | **⌘S** / **⌥⌘B** |
| Find the source position in the PDF / Jump back to source | **⌥⌘J** / Double-click the PDF text |
| Go back / forward in PDF history (build 26 onward) | <kbd>⌘[</kbd> / <kbd>⌘]</kbd> |
| Switch to the previous / next manuscript tab | <kbd>⇧⌘[</kbd> / <kbd>⇧⌘]</kbd> |
| Reveal the source file / Reveal the compiled PDF in Finder | **⌘R** / **⇧⌘R** |
| Open the outline / Search the manuscript | **⌥⌘O** / **⇧⌘F** |
| Go Home / Open another tab / Close the current manuscript | **⌘0** / **⌘T** / **⌘W** |

By default the PDF sits beside the main file and shares its base name. If a build fails, the last successful PDF stays available. Click **Log** to investigate. If another app changes the source on disk, autosave pauses so you can review the other version. Builds may run project configuration and scripts. Trust only projects whose source you know.

## Build from source

You’ll need an Apple Silicon Mac, Xcode Command Line Tools, Python 3 with pip and a local copy of LaTeX Workshop **10.19.0**. The first build downloads and caches CMake, whisper.cpp and the multilingual Whisper Turbo model (about 574 MB) in `build/speech/`. The script verifies the SHA-256 checksums of the source archive and model. The resulting app supports offline dictation.

If that extension version is installed in the default VS Code extensions folder, run `./build.sh` followed by `./package-dmg.sh`. To keep the extension in a separate directory, use the VS Code CLI.

```bash
"/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" \
  --extensions-dir "$PWD/build/workshop" \
  --install-extension James-Yu.latex-workshop@10.19.0
LATEX_DESK_WORKSHOP="$PWD/build/workshop/james-yu.latex-workshop-10.19.0" ./build.sh
./package-dmg.sh
```

[Architecture and MCP tools](docs/ARCHITECTURE.md) · [Testing](docs/TESTING.md) · [Offline guide source](docs/USER_GUIDE.html) · [MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
