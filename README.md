# DevBar

A macOS menu bar app for the websites you build for yourself.

Say you made a small dashboard that only runs on your Mac. Normally you have to open a terminal and start its dev server every time you want to look at it. DevBar runs the server in the background instead, so your dashboard is always one click away in the menu bar.

<img src="docs/screenshot.png" width="362" alt="The DevBar panel with two running and two stopped projects">

## Install

Needs macOS 13 and Xcode's Swift tools.

```bash
./build.sh --install  # builds DevBar, installs it in /Applications and opens it
```

## Add a website

1. Click the DevBar icon in the menu bar, then **Add project**.
2. Pick a project. DevBar lists the ones in `~/Developer` that have a `dev` or `start` script in their `package.json`. For anything else, use **Choose another folder…**.
3. Check the suggested command and port, then click **Add and start**.

Once the server is running, **Open** shows the website in your browser.

To have a website always available, turn on **Start automatically when DevBar opens** for the project and **Open DevBar at login** in Settings.

## Good to know

- Quitting DevBar stops all servers. If it crashes or is reinstalled, they keep running and the next launch picks them up.
- `{port}` in a command is replaced with the project's port. `PORT` is set too, and `BROWSER=none` stops Vite from opening a tab.
- `PATH` comes from your interactive shell and is read once per launch, so restart DevBar after changing `~/.zshrc`.
- Projects are saved in `~/Library/Application Support/DevBar/projects.json`. Quit DevBar before editing it by hand.
- Logs are in `~/Library/Logs/DevBar/`, one per project, cleared on every start.

## Development

```bash
./build.sh  # builds build/DevBar.app without installing it
swift test
```

## License

[MIT](LICENSE)
