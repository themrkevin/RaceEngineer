# RaceEngineer Overview

RaceEngineer is a SwiftUI companion app for Gran Turismo 7 (GT7). It connects to a
GT7 session, presents live driving telemetry, records sessions for later inspection,
and provides a race-engineering workflow for asking setup questions.

## What the App Can Do

### Live telemetry dashboard

- Connect to a GT7 host over UDP using the GT7 telemetry protocol.
- Receive and decode telemetry at 60 Hz.
- Display speed in MPH and KM/H, current gear, and suggested shift gear.
- Display engine RPM with shift-light and redline state.
- Monitor oil temperature, water temperature, turbo boost, fuel level, and fuel percentage.
- Monitor throttle, brake, clutch, steering input, and four-corner tire temperatures.
- Display lap number, lap times, best lap, race position, and total cars when available.
- Adapt the dashboard for portrait and landscape cockpit layouts.
- Show connection, session phase, and telemetry recording status.
- Use a mock telemetry provider for previews and local development.

### Session recording and playback

- Start and stop manual telemetry recording from the dashboard.
- Enable automatic recording for an active telemetry connection.
- Persist raw telemetry frames as `.race` binary session files.
- Batch disk writes to reduce overhead in the 60 Hz recording path.
- Track recording state, paused sessions, and dropped frames.
- Discover recorded sessions from the app's documents directory.
- Show session date, duration, frame count, and file size in the session log.
- Validate `.race` headers and frame boundaries before playback.
- Stream a recorded session back through a telemetry provider at a configurable speed.

The session detail screen exposes a `Review Session` action, but the UI wiring for
launching playback from that action is still a future feature slice.

### Race-engineering analysis

- Select a recorded session as analysis input.
- Load and inspect recorded packets asynchronously with progress reporting.
- Detect telemetry events and analyze corner-performance windows.
- Extract corner evidence for use in a tuning request.
- Prepare a tuning request from telemetry evidence, the driver's written feedback, and a car setup snapshot.
- Validate that an AI response can be traced back to the supplied telemetry evidence.
- Present tuning recommendations and a concise response to the driver.

The application prepares requests with telemetry evidence, setup data, and driver
feedback. The current Gemini REST adapter is still being extended to serialize all
of that context into its provider prompt.

### Text and voice interaction

- Submit typed questions about the car setup and driving behavior.
- Use fallback local speech transcription when live voice transport is unavailable.
- Connect to Gemini Live for streaming audio input and output.
- Receive input and output transcripts, streamed response audio, interruptions, and turn completion events.
- Support Gemini Live tool-call contracts for future application actions.
- Speak the formatted tuning response and allow the driver to stop playback.
- Resolve Gemini credentials through the app's Keychain-backed credential provider.

## Project Setup

The workspace contains two cooperating Swift projects:

- **RaceEngineer**: the iOS SwiftUI application. It owns composition, navigation,
  dashboard presentation, session-log screens, credential access, and the integration
  of telemetry and AI services.
- **RaceEngineerAI**: a standalone Swift Package and umbrella product. It re-exports
	shared AI contracts, Gemini adapters, speech-to-speech contracts, and tuning
	modules. It depends on the local `CarPerformanceTuningKit` package for setup and
	tuning domain models.

`TelemetryKit` and `CarPerformanceTuningKit` live inside the RaceEngineer project as
local packages. `RaceEngineerAI` imports `CarPerformanceTuningKit` by path, while the
iOS app imports the AI products it needs.

## Architecture Flow

```mermaid
flowchart TD
	gt7["Gran Turismo 7"] -->|"UDP 60 Hz telemetry"| provider["GT7TelemetryProvider"]
	provider --> packet["GT7Packet and TelemetryPacket"]
	packet --> vm["TelemetryViewModel"]
	vm --> dashboard["SwiftUI Dashboard"]
	dashboard --> widgets["Speed, RPM, inputs, tires, fluids, timing"]

	provider --> recorder["TelemetryRecorder"]
	recorder --> racefile[".race session file"]
	racefile --> library["RecordedSessionLibrary"]
	library --> logs["Session Logs UI"]
	racefile --> playback["RecordedSessionProvider"]
	playback --> packet

	racefile --> loader["TelemetryEvidenceLoader"]
	loader --> inspector["Session inspector"]
	loader --> events["Event detector"]
	loader --> corners["Corner performance analyzer"]
	loader --> evidence["Corner evidence"]

	app["RaceEngineer iOS App"] --> root["AppCompositionRoot"]
	root --> keychain["Keychain credentials"]
	root --> tuningClient["GeminiTuningAIClient"]
	root --> liveClient["GeminiLiveVoiceClient"]
	evidence --> request["TuningRequestBuilder"]
	feedback["Driver text or speech feedback"] --> request
	setup["Car setup snapshot"] --> request
	request --> tuningClient
	tuningClient --> response["TuningResponse"]
	liveClient --> voiceEvents["VoiceEvent stream and audio"]
	voiceInput["Typed message or microphone audio"] --> liveClient
	response --> advisor["Tuning Advisor UI"]
	voiceEvents --> advisor

	subgraph re["RaceEngineer"]
		app
		root
		dashboard
		logs
		advisor
	end

	subgraph tk["Local package: TelemetryKit"]
		provider
		packet
		recorder
		library
		playback
	end

	subgraph ai["RaceEngineerAI Swift Package"]
		contracts["RaceEngineerAIShared contracts"]
		tuningClient
		liveClient
		speech["RaceEngineerAISpeechToSpeech"]
		tuning["RaceEngineerAICarPerformanceTuning"]
	end

	contracts --> tuningClient
	contracts --> liveClient
	liveClient --> speech
	tuningClient --> tuning
	tuning --> response
```

## Dependency Direction

```mermaid
flowchart LR
	app["RaceEngineer app"] --> telemetry["TelemetryKit"]
	app --> tuningKit["CarPerformanceTuningKit"]
	app --> aiFacade["RaceEngineerAI"]
	aiFacade --> shared["RaceEngineerAIShared"]
	aiFacade --> providers["RaceEngineerAIProvidersGemini"]
	aiFacade --> speech["RaceEngineerAISpeechToSpeech"]
	aiFacade --> tuning["RaceEngineerAICarPerformanceTuning"]
	providers --> tuningKit
	speech --> providers
	tuning --> providers
```

The contracts in `RaceEngineerAIShared` keep the application-facing interfaces
independent from Gemini-specific transport details. This leaves provider adapters
replaceable while keeping the tuning and voice workflows testable with mock clients.

The dependency graph above reflects the current package manifest. In particular,
`RaceEngineerAICarPerformanceTuning` currently depends on
`RaceEngineerAIProvidersGemini`. The preferred direction is for tuning code to
depend on shared contracts while Gemini remains an adapter, allowing another AI
provider to be added without changing the tuning module.

## Current Architectural Gaps

The implementation is moving toward a provider-independent,
composition-root-driven architecture. Remaining integration work includes:

- Move telemetry provider selection out of `TelemetryViewModel` and into
	`AppCompositionRoot` or another composition boundary.
- Remove the tuning module's direct dependency on Gemini providers.
- Include setup and telemetry evidence in the Gemini REST prompt.
- Wire the session detail `Review Session` action to recorded playback.
- Consider promoting `RaceEngineerAI` from an umbrella export target to a true
	facade if centralized AI orchestration becomes necessary.
