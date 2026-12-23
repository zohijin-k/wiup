# Security

Use private vulnerability reporting in the hosting repository when available. If unavailable, ask the maintainer for a private contact without posting sensitive details. Do not post real SSIDs, passwords, address lists or history files in public issues.

Automatic switching is optional and interrupts the Mac’s connection. Enable it only for trusted networks you have permission to use. A matching SSID alone cannot prove network identity. This version uses saved macOS networks and never asks for a router password. Local data is stored in the current user's Application Support folder. No analytics service is used.

Same-network recovery requires separate opt-in and stores the permitted SSID and BSSID locally. These identifiers can be imitated. They restrict where wiup initiates recovery and do not authenticate a router. macOS controls association to a saved network and may select a different access point. Recovery can interrupt calls or transfers. Disable it to remove this grant. Channel scans do not persist neighboring network identifiers.

## Travel profiles

Register only networks you trust. Profiles store the name, BSSID, label, a short local quality history and any chosen backup. A change in BSSID can prevent a planned failover. Identifiers alone cannot authenticate an access point. The OS selects the actual connection. A successful failover can use metered data until the user switches back. A failed verification triggers a guarded attempt to restore the source. No tethering controls or router settings are changed.

The optional sign-in check is enabled by default. It sends a fixed, anonymous HTTP request to captive.apple.com over Wi-Fi. The response is untrusted. The probe examines at most 8 KiB in memory and never follows redirects, embeds a page or submits credentials. Only an explicit user action opens the fixed Apple URL in the default browser. A portal indicator is a hint, not a guarantee of safety. Keep history files, profile names and identifiers out of public bug reports.

## Connection measurements

wiup samples interface byte counters during the existing ping check. Raw counters and the five-minute comparison window stay in memory. Ping summaries, findings and the last manual test are stored locally. Registered access points also keep up to six manual results for comparison over seven days. The speed test uses macOS networkQuality only on request and may consume significant data. These measurements do not trigger switching or alerts on their own.

## Wi-Fi link checks

wiup uses CoreWLAN link information during observations and checks the source and candidate radios before invoking a Wi-Fi change. Open, legacy, unrecognized and unsupported link modes do not qualify for automatic changes. A different BSSID for an enrolled name is a reason to pause. This can also happen with legitimate roaming. The Mac chooses the final association. Radio names, addresses and advertised capabilities cannot authenticate the operator. wiup cannot prevent macOS auto-join, filter traffic or guarantee detection of impersonation.

Only enrolled personal profiles retain a security baseline. A reported WPA3-only baseline is never automatically lowered to transition mode or WPA2. Removing that profile removes its baseline. No list of nearby network identifiers is recorded. Security alerts contain no network name and reuse the existing notification preference.

## Interpreting the security report

Opening the report reuses observations without sending a new probe or storing additional identifiers. A manual refresh requests a regular observation. Reports expire after 90 seconds. An expected portal probe response does not validate a sign-in page. Skipped, disabled and inconclusive checks are displayed separately. The report does not verify operator identity, detect DNS or traffic interception, or assess router vulnerabilities.

## Adaptive retries

Only receipts linked to the current reconnect grant or approved quality pair can affect retries. Local references use existing receipt IDs. Two negative follow-ups within seven days can delay another operation. This cannot authorize a new access point or shorten an existing cooldown. Removing the authorization or clearing history clears its references. Manual changes and emergency backup connections do not contribute.
