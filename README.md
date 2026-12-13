# Vice City Radio for iPhone

may contain errors, SOMEONE WITH PAID LICENSE PLEASE UPLOAD TO APP STORE

A native SwiftUI iPhone player for the extracted radio library in the parent folder. It works offline after the library has been copied onto the phone.
Translated from Leonida Radio and will need library folder to get the radio and podcast media.

only addition is the dj_track_cues that tracks dj saying what song is coming up or what was playing before. WIP feature

## What it does

- Reads `stations.json`, track titles, station logos, and the bundled radio programming rules.
- Builds a continuous radio schedule with station music, DJ clips, idents, ads, news, and scheduled mixes.
- Includes on-demand playback for the extracted podcast/show episodes.
- Plays the library's Ogg Opus audio directly, with lock-screen controls and background audio.
- Offers device system-volume and AirPlay route controls, plus a local sunny/rainy DJ weather preference. NO LOCATION WEATHER
- Copies the selected library into the app's private Documents folder for dependable offline use.

The app project does **not** bundle the 5.2 GB audio library. On iPhone, first transfer the extracted `library` folder using AirDrop, iCloud Drive, or Files. Open the app and choose that folder when prompted. Keep several GB free on the phone for the imported copy.

## Build and sideload with Xcode

1. Open `GTA6Radio.xcodeproj` in Xcode.
2. Connect and trust your iPhone, then select it as the run destination.
3. In **Signing & Capabilities**, select your Apple development team. Xcode uses the bundle identifier `com.local.leonida-radio`; change it if your team requires a unique identifier.
4. Press **Run**. For a personal sideload, a free Apple ID works; iOS may require you to re-sign the app periodically.
5. Transfer the extracted `library` folder to the phone. Import it from the app's first-run screen.

The target is iOS 17 or later. No network connection or desktop server is used during playback.

## Notes

- The phone needs enough free storage for the local library copy. Copying can take several minutes.
- DJ weather is a local preference: Sunny/Clear, Rain/Storm, or Off. The supplied audio metadata only distinguishes “good” and “bad” weather lines; no location or live weather service is used.
- DJ and weather/time voice-over clips are mixed over songs using the source rules, with matching amber intervals on the progress slider. Music is ducked while a voice-over plays.
- Podcast positions are saved locally and restored when the same episode is selected again. Previous moves back through every played audio item, including DJ clips, ads, news, and idents.
- Background playback uses iOS's standard playback audio-session category; use the in-app system route picker to send audio to AirPlay/HomePods.
- The source metadata does not pair every general DJ clip with a specific song. Entries in `GTA6Radio/Resources/dj_track_cues.json` make mapped cues play before or after their songs every time they are scheduled.
- In Xcode's Debug configuration, Vice City FM starts with “Shattered Dreams” and alternates weather and DJ-over-song voice-overs across the first five songs. It uses rainy lines for Rain and sunny lines otherwise (including Off) to guarantee the weather test. Check the Xcode console for cue/overlay debug messages. This forced test schedule is excluded from Release builds.
- The app uses the programming tables shipped with the supplied Leonida Radio source. Its MIT license is included as `LICENSE`.
- This is an unofficial fan-made utility and is not affiliated with or endorsed by Rockstar Games or Take-Two Interactive. Use only audio from your own game copy and do not redistribute extracted game audio.
