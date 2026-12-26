# Work Log for iPhone and Apple Watch

The iPhone and Apple Watch version of [Work Log](https://github.com/on404/WorkLog): check in and out, see your week and month, and send a clean monthly report of the days and hours you worked. In English and Hebrew (right to left).

Everything stays on your phone. No account, no server, no ads.

## What it does

**Check in and out**
- One big button, plus breaks. Touch and hold it to pick another time.
- Several jobs or projects, notes on entries, and a calendar of the month where you can add entries or mark vacation, sick days and holidays.
- Israeli holidays are worked out on the phone (no internet needed).

**Your week and month**
- The weekly goal is split over your work days. It restarts each month, so a week that crosses into a new month is cut at the 1st.
- Shows today's goal, what's left and "if you stop now" forecasts, with a chart of the week and a year view.

**Reports**
- PDF, Excel (.xlsx) and CSV. The PDF shows only the days, check-in and check-out times, hours, the number of work days and total hours.
- Optional: your name, employer, weekly totals and a signature line.

**Pay and tax (in the app only, never in the report)**
- Israeli overtime rules: 125%/150%, the rest day and holidays (by the clock: a Friday night shift gets 150% from midnight), part-time "extra hours", monthly salary with global overtime, travel refund, vacation and sick-day balances.
- Payslips (PDF or a photo, read on the phone), with a yearly estimate of whether you can claim income tax back (Form 135). They stay out of the iPhone's iCloud backup; the app's own backup file has their numbers.

**Everywhere on your iPhone**
- Home Screen and Lock Screen widgets, with buttons, including a Today's goal ring.
- A Live Activity in the Dynamic Island and on the Lock Screen, with a live timer and a Check out button. iOS ends a Live Activity after 8 hours: opening the app, or the "Keep the timer on" button that shows after 7 hours, starts it again.
- A Control Center button (iOS 18), and Siri / Shortcuts ("Check in with Work Log").

**Automatic check-in (optional)**
- Checks you in when you arrive at a workplace and out when you leave.
- A workplace can have several spots (a campus, a hospital). Each automatic check-in or check-out shows a notification with Undo.
- An iPhone can watch 20 spots in all your workplaces together; the app shows how many you use.
- After an automatic check-in, tap the notification to show the live timer: iOS doesn't let an app start it in the background.
- Your location is never stored or sent.

**In the car (CarPlay)**
- From iOS 26, CarPlay shows iPhone widgets and Live Activities. Add the small Work Log widgets in Settings › General › CarPlay › your car › Widgets. On a touch screen the Check in / out button works from there.
- While you're at work the live timer is on CarPlay's Dashboard (and in the Apple Watch's Smart Stack).
- Siri works too: "Check in with Work Log".
- There is no separate CarPlay app: Apple only allows apps that help with the drive itself.

**Reminders**
- When today's goal is reached, and "forgot to check out?" (with "Still working").
- Smart reminders that learn your usual start and finish times.

**Privacy and backups**
- An app lock with Face ID, Touch ID or your passcode.
- Backups with an optional password. They use the same file format as the Android app, so you can move between Android and iPhone, password-protected backups included. They hold your entries, settings, workplaces and payslip numbers.
- A weekly backup can be saved to the Files app, and you can import hours from CSV or Excel.

**Apple Watch**
- Check in, check out and take breaks from your wrist, with today's and the week's progress and watch-face complications. It syncs with the iPhone.

## Requirements

- iPhone with iOS 17 or later (iOS 18 adds the Control Center button).
- Apple Watch with watchOS 10 or later.

## Building

The Xcode project is generated from `project.yml`:

```sh
brew install xcodegen
xcodegen generate
open WorkLog.xcodeproj
```

To run on a real iPhone, choose your team in *Signing & Capabilities* for the four targets. The app group `group.io.github.on404.worklog` must be enabled for your team.

The shared logic (no UI) is also a Swift package, so it can be tested on any computer, Linux included:

```sh
swift test
```

## Continuous integration

Every push runs two workflows:

- **Core logic (Linux):** the shared rules' unit tests.
- **iPhone and Apple Watch (macOS):**
  - Builds the app, widgets and watch app, then runs unit tests and UI tests on a simulator.
  - Takes screenshots in English and Hebrew.
  - Checks that the PDF report shows only days and hours.
  - Builds an unsigned `.ipa`.
  - The `.ipa`, screenshots, reports and test results are published to the [`ci-output`](../../tree/ci-output) branch, and to each run's `ios-output` artifact.

An unsigned `.ipa` can't be installed as is. It needs signing with an Apple Developer account, or a tool such as AltStore or Sideloadly.

## License
Copyright © 2026 on404. Work Log is free software under the [GNU General Public License, version 3](LICENSE): you can
use, change and share it, and if you share your own version, its source code has to be available under the same
license. It comes without any warranty.
