# Security Policy

## Supported versions

Only the latest release of ChargeSurf receives fixes.

## What runs with privileges

`install.sh` asks for your password once (`sudo`) and installs a small background service (`chargesurfd`) that runs as root. It only reads battery data, reads the SMC for temperatures and writes macOS's own charge-limit setting. It opens no network connections. The menu bar app and the widget run as your user; the widget is sandboxed. You can read every script and source file before installing, or install with Homebrew, which builds from source.

## Reporting a vulnerability

Please report security problems privately through GitHub's **Report a vulnerability** button on the [Security tab](https://github.com/mirakoz/ChargeSurf/security), not in a public issue. You should get a first reply within a few days. Please include the macOS build, what you did and what happened.
