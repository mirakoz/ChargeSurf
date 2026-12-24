# Security Policy

## Supported versions

Only the latest release of ChargeSurf receives fixes.

## What runs with privileges

`install.sh` asks for your password once (`sudo`) and installs a small background service (`chargesurfd`) that runs as root. It reads battery data, reads temperatures and fan speeds from the SMC, and writes macOS's own charge-limit setting. If, and only if, you choose a fan speed in the app, it also writes the fan's mode and target speed to the SMC and gives the fan back to macOS afterwards (`src/fan.c`). The app asks for a fan speed through the service's settings file, which administrators can write; the service keeps every speed within the fan's own limits and raises it when the chip is hot. The service opens no network connections. The app makes one kind of request, and only if you agreed to it: it asks GitHub for the number of the latest release, once a day (`src/Updates.swift`). It reads only a version number from the answer and builds the links itself. Nothing is downloaded until you click Update Now. The download must carry an Ed25519 signature made with a key that is kept off GitHub (the public half is in the source), it must be ChargeSurf, and it must be exactly the version you were shown; otherwise nothing is installed. The installer runs as your user, without `sudo`, and puts the previous version back if it fails. Updating the background service still asks for your password. The menu bar app and the widget run as your user; the widget is sandboxed. You can read every script and source file before installing, or install with Homebrew, which builds from source.

## Reporting a vulnerability

Please report security problems privately through GitHub's **Report a vulnerability** button on the [Security tab](https://github.com/mirakoz/ChargeSurf/security), not in a public issue. You should get a first reply within a few days. Please include the macOS build, what you did and what happened.
