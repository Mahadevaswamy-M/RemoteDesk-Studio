# RemoteDesk Studio

RemoteDesk Studio is a local-network remote desktop prototype with a Flutter mobile client, React host dashboard, Node.js/Express + WebSocket server, and a Python desktop agent.

The host owner explicitly approves **VIEW** or **CONTROL** mode before a connected viewer can interact with the desktop. The project is intended for trusted local-network use and academic demonstration.

## Project components

- **mobile/** — Flutter application source.
- **website/** — React dashboard source and prebuilt dashboard assets.
- **server/** — Express API, WebSocket streaming/session coordination, and MongoDB persistence.
- **agent/** — desktop capture/input agent and supporting Python utilities.
- **notifications/** — Windows notification bridge project.
- **setup/** — Windows setup scripts and Android-related setup assets.
- **Start-Mac.command / Start-AI.cmd / RemoteDesk.cmd** — platform-specific launch scripts.

## Requirements

- Node.js and npm.
- Python 3.
- MongoDB Community Server.
- Flutter SDK for building the mobile application.
- macOS or Windows for the corresponding desktop workflow.

The Flutter source and package manifests are included. The native Android Gradle scaffold is not bundled; the Windows setup workflow can copy it from an existing Flutter project or create a fresh scaffold.

## Run the web/server + desktop workflow

### macOS

1. Install Node.js, Python 3, Homebrew, and MongoDB Community.
2. Start MongoDB:

   `brew services start mongodb-community`

3. Extract this repository and open a Terminal in the project folder.
4. Run:

   `chmod +x Start-Mac.command && ./Start-Mac.command`

5. Follow the launcher prompts. Open the local dashboard at `http://localhost:5000`.
6. Approve VIEW or CONTROL mode in the desktop agent. Pair the phone using the QR code shown by the host dashboard.

The first launch installs server and Python-agent dependencies. macOS may ask for Screen Recording and Accessibility permissions for Terminal.

### Windows

Extract the repository and run `RemoteDesk.cmd`. Follow the setup prompts to install dependencies, start the server/agent, and configure the Flutter mobile build.

## Build the web dashboard manually

From `website/`:

```bash
npm ci
npm run build
```

## Run server tests

From `server/`:

```bash
npm ci
npm test
```

## Flutter mobile app

From `mobile/`:

```bash
flutter pub get
flutter run
```

A native Android scaffold may need to be generated or copied into `mobile/` before running the Android build. See `README.md` in this repository for the project-specific first-run instructions.

## Safety and privacy

- Use only a trusted local network. This project is not configured for public internet exposure.
- Pairing credentials grant access to the current session; do not share QR codes or pairing tokens.
- Approve CONTROL only for people you trust. Disconnect viewers when finished.
- Review the network/security configuration before any deployment beyond a local demonstration.
- Do not commit API keys, local runtime credentials, personal device identifiers, private user data, or generated build/cache files.

## Developer

**Mahadevaswamy M**  
MCA Student · Software Development  
[GitHub profile](https://github.com/Mahadevaswamy-M)
