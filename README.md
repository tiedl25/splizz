# splizz

Splizz is a cross-platform Flutter app for splitting shared costs with friends, roommates, or small groups. It is designed for everyday use when you need to record expenses quickly, keep balances clear, and avoid manual calculations.

The app is built offline first. Data is stored locally so it remains usable without a connection, and it syncs through Supabase when online. That makes it suitable for both casual one-time trips and ongoing shared households or groups.

## Screenshots

<table>
	<tr>
		<td align="center">
			<img src="assets/screenshot01.png" width="300" alt="Create a new group screen" />
			<br />
			<strong>Create a group</strong>
			<br />
			Start a new group and add members.
		</td>
		<td align="center">
			<img src="assets/screenshot02.png" width="300" alt="Choose a cover image for a group" />
			<br />
			<strong>Choose a cover image</strong>
			<br />
			Pick a cover to identify the group.
		</td>
	</tr>
	<tr>
		<td align="center">
			<img src="assets/screenshot03.png" width="300" alt="Select a member color" />
			<br />
			<strong>Set member colors</strong>
			<br />
			Use colors to keep participants easy to distinguish.
		</td>
		<td align="center">
			<img src="assets/screenshot04.png" width="300" alt="Empty group overview" />
			<br />
			<strong>Add transaction</strong>
			<br />
			Enter title, amount, date and person who payed.
		</td>
	</tr>
	<tr>
		<td align="center">
			<img src="assets/screenshot05.png" width="300" alt="Group overview with one item" />
			<br />
			<strong>Additional settings for a transaction</strong>
			<br />
			Select participating members, and split details.
		</td>
		<td align="center">
			<img src="assets/screenshot06.png" width="300" alt="Cover image selection screen" />
			<br />
			<strong>Transaction overview</strong>
			<br />
			Review balances and expense breakdowns.
		</td>
	</tr>
	<tr>
		<td align="center">
			<img src="assets/screenshot07.png" width="300" alt="Group created with members and colors" />
			<br />
			<strong>Payoff summary</strong>
			<br />
			Settle balances between participants.
		</td>
		<td align="center">
			<img src="assets/screenshot08.png" width="300" alt="Empty transactions list" />
			<br />
			<strong>Share options</strong>
			<br />
			Export a payoff overview or transaction list.
		</td>
	</tr>
	<tr>
		<td align="center">
			<img src="assets/screenshot09.png" width="300" alt="Transactions list with entries" />
			<br />
			<strong>Group dashboard</strong>
			<br />
			See member balances and recent transactions.
		</td>
		<td align="center">
			<img src="assets/screenshot10.png" width="300" alt="Add transaction dialog" />
			<br />
			<strong>Share</strong>
			<br />
			Choose with whom you want to share the list.
		</td>
	</tr>
	<tr>
		<td align="center">
			<img src="assets/screenshot11.png" width="300" alt="Payoff dialog" />
			<br />
			<strong>Member details</strong>
			<br />
			Review totals and edit a participant.
		</td>
		<td align="center">
			<img src="assets/screenshot12.png" width="300" alt="Settings screen" />
			<br />
			<strong>Editor</strong>
			<br />
			Replace the group image and title.
		</td>
	</tr>
	<tr>
		<td align="center">
			<img src="assets/screenshot13.png" width="300" alt="Current balance overview" />
			<br />
			<strong>Current balance overview</strong>
			<br />
			A compact home screen with the overall balance.
		</td>
		<td align="center">
			<img src="assets/screenshot14.png" width="300" alt="Settings screen with login and support links" />
			<br />
			<strong>Settings</strong>
			<br />
			Adjust theme, account, and app information.
		</td>
	</tr>
</table>

## Features

- Track shared expenses and record transactions
- Use the app offline-first or offline-only
- Sync data across devices when online
- Sign in with Supabase authentication
- Keep a consistent experience across mobile platforms

## WiP
- Take pictures of receipts to add them as transaction

## Getting Started

1. Make sure Flutter is installed.
2. Provide the required Supabase and PowerSync values in `keys.env`.
3. Run `flutter pub get`.
4. Start the app with `flutter run`.

## Web staging preview

In VS Code, select **Splizz Web (staging)** in Run and Debug and press F5.
The launch task uses Python 3 to read `DEBUG_SUPABASE_URL`,
`DEBUG_SUPABASE_ANON_KEY`, and `POWERSYNC_DEBUG_URL` from `keys.env` and
writes only those public staging settings to an ignored Dart defines file.
Use the staging project's publishable or legacy anon key.

To build and serve the same preview from a terminal:

```bash
bash tool/build_web.sh --staging
python3 -m http.server 8080 --bind 127.0.0.1 --directory build/web
```

Open `http://localhost:8080`. Use a staging account. For email confirmation links,
allow the preview origin in the staging Supabase Auth redirect settings. The
preview requires an account and uses browser storage for its local sync database.

The web build excludes `keys.env`. When updating the pinned PowerSync version,
run `dart run powersync:setup_web` to refresh the worker and SQLite WebAssembly
assets in `web/`.

## Invitations

New invitations can open in the Android app or on the web. Android recipients
join with a regular account. If signed out, Splizz keeps the invitation open
through sign-in. Group owners can turn on **Guest link** in the native or web
Share dialog to offer **Join as guest** on the website.
Guest links expire after 24 hours. On the web, guests can view and edit
expenses without an email or password. Use the **Manage guest access** menu to
disable the link or revoke existing anonymous memberships.

Apply the guest invitation migration and enable anonymous sign-ins in Supabase
Auth before enabling this flow on a deployment. For native staging builds, set
`--dart-define=SPLIZZ_GUEST_WEB_URL=https://your-staging-web-host/` so links
open the web deployment connected to the same backend. Allow the web
invitation URLs in the Supabase Auth redirect settings so email confirmation
can return users to their invitation. Guests can create an account from
Settings to keep their existing membership.

To enable Android link handling in production, serve
`https://splizz.tiedl.rocks/.well-known/assetlinks.json` with the package
`de.tmc.splizz` and the SHA-256 fingerprint of the installed release signing
certificate. Use the Play App Signing certificate for Play installs.
Until the association is verified, invitation links open in the browser.

## Release

Run `bash tool/build_web.sh` to build against the production values
`SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `POWERSYNC_URL` in `keys.env`.

An beta build is available on [Google Play](https://play.google.com/store/apps/details?id=de.tmc.splizz).

## Android device tests

The Patrol suite drives Android's photo picker, camera, crop screen, and share sheet. It
runs offline under `de.tmc.splizz.devicecheck`, a separate installation from the
normal Splizz app. The Android instrumentation APK provides a local share receiver
that decodes both PNG exports and checks the Excel workbook for the test expense.

Start an Android 36 emulator with the system language set to English, then run:

```sh
dart pub global activate patrol_cli 4.10.0
flutter devices
bash tool/test_android_device.sh emulator-5554
```

Pass the emulator ID reported by `flutter devices`. The same command runs on a CI
runner with a booted emulator and the Flutter and Android SDKs. The suite inserts
its own gallery image and removes it when the run finishes.

The signed-in Android journey is opt-in. With the disposable dev accounts
exported as described below, run:

```sh
bash tool/test_android_staging.sh emulator-5554
bash tool/test_android_staging.sh emulator-5554 --https
bash tool/test_android_staging.sh emulator-5554 --offline-restart
bash tool/test_android_staging.sh emulator-5554 --network-restart
bash tool/test_android_staging.sh emulator-5554 --expired-session
bash tool/test_android_staging.sh emulator-5554 --revoke-member
```

The runner creates a dev-only group and a reusable invitation, opens the link
through Android, and verifies that the owner can see the member's expense after
sync. It removes the fixture on exit. The test receives credentials through a
temporary loopback connection, and the APK contains only the bridge token.

The `--https` run delivers the public share URL to the test APK before its
first Flutter screen. The member signs in and accepts the pending invitation
without opening the link again. The Android intent targets the test package,
so verification of the published app's domain association is separate.

The `--offline-restart` run disconnects PowerSync, adds an expense through the
UI, and checks that Supabase has received nothing. The runner force-stops the
isolated test package between two instrumentation runs. The second run reopens
the on-disk expense, splits, and upload queue before reconnecting, then checks
that the owner sees one synced expense.

The emulator-only `--network-restart` run disables Wi-Fi and mobile data and
waits for Android to report no default network. It edits an existing expense,
force-stops the test app, and checks that the signed-in member can still see
the queued edit after restarting offline. After restoring networking, it
checks the same expense ID, the new splits, and the owner's UI. The fixture
restores the original network settings when the runner exits.

The `--expired-session` run uses the same restart sequence and marks the
reopened client's session expired while the edit is still queued. It
verifies that Supabase refreshes the same member's session and that the
successful edit upload uses the refreshed token. The dev project's token
lifetime settings stay in place.

The `--revoke-member` run queues an expense edit while PowerSync is
disconnected, removes the member's grant, then reconnects. It waits for the
upload queue to drain, verifies the group disappears from the member's list,
and checks that the owner still sees the original expense and splits.

The Flutter suite also compares screenshots of the expanded expense editor,
the photo-less group editor, and the share dialog at 360 logical pixels wide
and 140% text size. Review intentional visual changes before updating them with
`flutter test --update-goldens test/offline_app_test.dart --plain-name 'visual checkpoint'`.

## Dart coverage baseline

Run the regular Flutter suite and the three Android Patrol flows on the same
source revision, then merge the Dart line hits:

```sh
bash tool/test_coverage.sh emulator-5554
```

The merged LCOV report is generated at `build/test-coverage/combined.info`.
The regular suite and each Android flow also have their own report in that
directory. Lines exercised by several suites count once in the combined report.
The retained `PayoffExpansionListTile` layout is excluded from line coverage
because the current transaction list uses `PayoffTile`. The merge applies the
Dart coverage ignore range to both Flutter and Patrol results.

| Suite | Passing tests | Dart lines covered |
| --- | ---: | ---: |
| Flutter unit, widget, and local integration | 144 | 3,692 / 3,860 (95.6%) |
| Flutter plus Android gallery, camera, and sharing | 147 | 3,750 / 3,861 (97.1%) |
| Flutter, Android, live dev backend, and simulated release startup | 150 | 3,772 / 3,861 (97.7%) |

The test count lists distinct tests. The simulated release run reuses the
startup tests from the Flutter suite and adds one release-only editor test.
The Android staging journeys run separately from this line coverage baseline.

The baseline counts Dart source lines reported by the coverage tools. The
Android tests run on API 36. Sign-in recovery, storage, and sync retry tests use a
temporary PowerSync database and simulated service responses. Verification of
deployed PowerSync sync and Supabase policies requires an isolated staging
backend and test accounts.

## Live dev-backend test

This opt-in suite uses the existing Supabase and PowerSync debug settings in
`keys.env`. It needs two distinct, email-confirmed password accounts in that
Supabase project. Use disposable accounts without MFA. Set the following
environment variables in your shell or CI secret store:

| Variable | Value |
| --- | --- |
| `SPLIZZ_STAGING_OWNER_EMAIL` | Owner account email |
| `SPLIZZ_STAGING_OWNER_PASSWORD` | Owner account password |
| `SPLIZZ_STAGING_READER_EMAIL` | Limited-access test account email |
| `SPLIZZ_STAGING_READER_PASSWORD` | Limited-access test account password |

Run from the project root on a Flutter host with the native PowerSync runtime:

```sh
bash tool/test_staging.sh
```

The test seeds an offline expense in a temporary local database, uses the app's
sign-in migration, and interrupts the expense upload twice. The first attempt
fails before reaching Supabase. On the next attempt, Supabase saves the expense
but the test drops the successful response. It checks that the replay drains
the upload queue and leaves exactly one expense with its original splits.
It also verifies that a limited-access member receives the owner's
edit and can add or edit expenses and their splits. It also checks that
non-members cannot add or edit expenses and that deleting expenses requires
full access. It checks isolation against a second group and verifies that
revoking a grant removes access in Supabase and on the synced device database.
It also verifies that a member can rejoin through a reusable invitation and
that a repeated claim preserves the existing grant. Apply the
[reusable invitation migration](supabase/migrations/20261217000100_restore_reusable_invitation_links.sql)
to the dev database before running this check.
The fixture groups have unique IDs and the test removes its own rows during
cleanup. If a run is interrupted, look for the
`Staging sync fixture` group under the disposable owner account.

Keep the test passwords in the environment. The app bundles `keys.env`, so it
should contain only the existing client configuration. The runner is separate
from the offline suite and its coverage baseline.

Apply the [atomic expense edit migration](supabase/migrations/20261218000000_save_expense_edit.sql)
before running the updated live tests or deploying the updated app. The new
uploader sends each edit and its complete split list in one RPC. Older builds
can continue using the existing table writes. Separate writes from those
builds can still overlap.

The live test queues edits to the same expense in two disconnected PowerSync
databases. The owner replaces a split, and the member keeps the original
participant and adds another. The test checks the final amount and exact split
rows in Supabase and on both clients. With staging credentials exported, also
run the schedule that drops the owner's successful RPC response after the
member's newer edit has committed:

```sh
SPLIZZ_TEST_INTERLEAVED_SPLITS=1 bash tool/test_staging.sh
```

The test checks that replaying the owner's edit clears its queue and preserves
the member's newer amount and splits on both clients.

To include the live Dart paths in a separate report, run these commands after
the Flutter and Android coverage run on the same source revision. The startup
test can also exercise the non-debug startup and editor controls with a simulated Play Store.

```sh
bash tool/test_staging.sh --coverage --coverage-path=build/test-coverage/staging.info
flutter test --dart-define=SPLIZZ_SIMULATE_RELEASE=true --coverage \
  --coverage-path=build/test-coverage/release-startup.info \
  test/app_startup_test.dart test/offline_app_test.dart \
  --name 'fresh startup|startup update|startup continues|release group and expense buttons'
python3 tool/merge_line_coverage.py build/test-coverage/with-staging.info \
  build/test-coverage/combined.info build/test-coverage/staging.info \
  build/test-coverage/release-startup.info
```

The browser smoke test covers the web database name and auth redirect. The
Flutter Chrome runner did not produce an LCOV report for this test.

```sh
flutter test --platform chrome test/app_startup_test.dart \
  --plain-name 'browser uses a web database name'
```
