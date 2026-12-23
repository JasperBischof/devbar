# DevBar

A macOS menu bar app that runs local dev servers in the background. Needs macOS 13 and Xcode's Swift tools.

```bash
./build.sh            # builds build/DevBar.app
./build.sh --install  # also installs it in /Applications and opens it
swift test
```

- Projects: `~/Library/Application Support/DevBar/projects.json`. Quit DevBar before editing it by hand.
- Logs: `~/Library/Logs/DevBar/`, one per project, cleared on every start.
- `{port}` in a command is replaced with the project's port. `PORT` is set too, and `BROWSER=none` stops Vite from opening a tab.
- Quitting stops all servers. If DevBar crashes or is reinstalled, they keep running and the next launch picks them up.
- `PATH` comes from your interactive shell and is read once per launch, so restart DevBar after changing `~/.zshrc`.
