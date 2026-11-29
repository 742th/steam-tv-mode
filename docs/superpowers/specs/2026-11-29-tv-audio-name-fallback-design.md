# TV audio selection when HDMI endpoint is not listed

## Context

The installer currently requires selecting an audio Item ID from the playback devices SoundVolumeView can enumerate during setup. Some TVs expose their HDMI audio endpoint only after Windows activates the TV display. In that state the installer may offer another output, such as S/PDIF, instead of the TV endpoint.

The earlier workflow accepted a distinctive audio name such as `Samsung` and resolved it after switching the display to TV Mode.

## Design

Keep the existing numbered playback-device list for TV audio. Add a final `Other` choice that prompts for a device-name substring, for example `Samsung`, and persists that value as `TvAudioName`. Keep `TvAudioId` for existing installations and explicit ID-based setup. The PC audio selection remains ID-based.

After enabling the configured TV display, TV Mode matches `TvAudioName` case-insensitively against the SoundVolumeView `Name` and `Device Name` fields. It uses the unique matching playback device. If no match appears, it retries for 15 seconds. If multiple devices match, it reports candidate names and IDs instead of choosing arbitrarily. Existing settings with only `TvAudioId` continue to resolve the exact Item ID.

## Verification

Test setup persistence for both the custom-name choice and existing ID selection. Test runtime resolution when the TV endpoint appears after display activation, including missing and ambiguous matches. Run the existing Windows PowerShell tests.
