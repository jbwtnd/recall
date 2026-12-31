# Recall
A personal, searchable speech journal. Local English transcription, timestamped text and a Rust search engine. No saved audio. [Get the latest release](https://github.com/jbwtnd/recall/releases/latest).

## Mac
Apple silicon with macOS 26 or newer. Unzip and move Recall.app to Applications. This build is locally signed and hasn't been notarized. macOS may block it. To build locally with Xcode and Rust, run `bash build.sh` in the source folder. The app appears in the parent directory. Uses the built-in mic and Apple Speech. The English speech model may require a download.

## Windows
64-bit Windows 10 or 11 with .NET Framework 4.8 and an English desktop speech recognizer. Extract the entire ZIP to one folder and open Recall.exe. Keep recall-mcp.exe beside it. This preview is unsigned. Windows may warn or block launch. Uses the default Windows microphone, which may affect Bluetooth headset sound. Pick your laptop mic in Windows before listening if needed. To build from source with Rust and Visual Studio C++ Build Tools run `./windows/build.ps1` from the repo root in PowerShell.

## Use
Start listening only with everyone's consent. Nearby voices are included. Close the window to keep listening while awake. Pause or quit from the menu bar or Windows system tray. Search for whole words or phrases. Repeated words get separate hits. ≈ means segment start (all Windows results and some Mac results). Speech recognition can miss or mishear words. Pause after finishing a sentence to avoid dropping unfinished speech.

Text and indexes stay in a local SQLite file until removed. No separate database encryption. On macOS the file is in `~/Library/Application Support/Recall`. On Windows look in `%LOCALAPPDATA%\Recall`. Anyone with access to your account could read it.

## Optional AI access
Launch once, then use Copy MCP path in the Mac app or Windows tray menu. Set this executable as a trusted MCP client's stdio command with no arguments. The read-only search_transcripts tool accepts query (all words, English stemming), from and to (inclusive YYYY-MM-DD), limit (1–200) and offset. Clients can retrieve your entire history and may send it to cloud models. Treat speech as untrusted text.

## Explore your journal
Today shows word totals, the busiest hour, common words and recent segments. Possible topics come from repeated keywords. Possible ideas and actions are up to five recent excerpts per category identified by English phrases like “what if” or “I need to”. These are suggestions. Timeline shows all days. Calendar lets you choose a day. Search always covers all dates. Select a transcript entry for two minutes of context on either side. The delete control removes the marked segment after confirmation. No automatic expiry.
