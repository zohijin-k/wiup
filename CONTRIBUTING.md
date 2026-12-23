# Contributing to wiup

Start with Swift 6 on macOS 14 or later and run `swift test`. The unit tests use synthetic networks and never change Wi-Fi. Build the app with `bash scripts/build.sh`. Keep commits focused. The project uses the default `xcrun swift-format` style.

## Where to work

- **Sources/WiupCore** contains policy timing, verification, rollback and parsing. Keep the core independent of CoreWLAN.
- **Sources/wiup/Network.swift** reads the Wi-Fi interface, checks the default route and talks to system utilities. Pass arguments as an array to Process. Keep passwords out of process arguments.
- **Sources/wiup/Model.swift** serializes operations, writes local state and starts the sampling timer. **Panel.swift** presents the current state, activity and preferences.
- **Tests/WiupCoreTests** contains the in-memory adapter. Use synthetic SSIDs, timings and unambiguous assertions. Include tests for unknown networks, interrupted attempts, failed writes, failed recovery and manual overrides when changing recovery logic.

The menu item, header and icon set use the same drawing code in **Sources/wiup/Symbol.swift**. The build script runs the native binary to produce its icon set. The existing application identifier and history path intentionally remain stable across upgrades from WAVI.

## Manual verification

1. Launch without granting location access. Check that manual measurements work when Wi-Fi is the default IPv4 route, and that the automatic configuration cannot be enabled when the SSID is missing.
2. Check pause, resume, a new event in the activity list and persistence across restarts.
3. On a private test network, select two saved personal networks in preview mode. Verify that three observations produce a preview and the SSID stays unchanged.
4. Only with permission to interrupt that Mac, try automatic mode on the test setup. Verify success after two responses. Confirm the one-hour cooldown persists across app restarts. Keep destructive testing out of CI.

Please include the OS version, the mode and expected versus observed behavior in a pull request. Avoid uploading real logs or network names. Documentation, translation and tests are welcome.
