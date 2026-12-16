# The command-line tool

Playthrough's tests run with its command-line tool, `playthrough`. The extension looks for it in this order:

1. The `playthrough.command` setting, when you set one.
2. `playthrough` on your PATH. Rokit, Aftman and Foreman put it there, and a project's `rokit.toml` pin is used, so the editor and CI run the same version.
3. The extension's own copy.

**Install** downloads the copy that matches this extension from the project's GitHub releases. It checks the download's SHA-256 against the checksum the extension carries, and refuses it if they differ.

Prefer Rokit? Run `rokit add BlockoutGames/playthrough` in the project, then reload the window.
