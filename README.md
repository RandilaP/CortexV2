# CortexV2

CortexV2 is a native macOS productivity assistant for organizing tasks into
tracks, planning a daily schedule, and interacting with tasks through chat. It
uses a local SQLite database, Apple Foundation Models for supported on-device
requests, and the Gemini API for requests that need cloud assistance.

## Requirements

- macOS 26.6 or newer
- Xcode 27.2 or newer
- A Mac that supports Apple Foundation Models for the on-device model features
- A Google AI Studio API key for Gemini-powered requests

The Xcode project resolves GRDB.swift using Swift Package Manager.

## Build and run

1. Clone this repository and open `CortexV2.xcodeproj` in Xcode.
2. Select the `CortexV2` scheme and your Mac as the run destination.
3. Build and run the app.
4. To enable Gemini requests, open the app's Settings and enter your own API
   key. Simple local actions and supported on-device requests can work without
   a Gemini key.

The project uses `com.example.CortexV2` as its default bundle identifier. Set
your own unique bundle identifier in Xcode before signing or distributing a
build.

## Data and privacy

- Task, schedule, routine, and chat-history data is stored locally in SQLite
  under the app's macOS Application Support directory.
- The Gemini API key is stored in macOS UserDefaults by this app. Do not put
  personal API keys in source files, commits, screenshots, or issue reports.
- When a request is routed to Gemini, the app sends the prompt and compact
  context derived from local productivity data to Google's Gemini API. Google
  handles that request under its applicable terms and privacy practices.
- Chat prompts and responses are also saved in the local interaction log.
- On-device processing does not send that request to Gemini, but the app may
  use Gemini for requests that need cloud assistance.
- Older builds stored the database in an App Group container. This version
  uses Application Support instead and does not migrate that older database
  automatically; back up or export any existing data before switching.
- The default bundle identifier has changed, so macOS may use a new preferences
  domain. Re-enter your Gemini API key and review your settings after upgrading.

Review the data flow and Google's current terms before entering sensitive
information or using a Gemini API key.

## Tests

Run the unit and UI test targets in Xcode, or use:

```sh
xcodebuild test -project CortexV2.xcodeproj -scheme CortexV2 -destination 'platform=macOS'
```

## License

No license is currently included. Public visibility does not grant permission
to reuse, modify, or redistribute this project. Contact the repository owner
for permission.
