# Changelog

GameLink's changes on top of moonlight-ios, newest first. Each entry says what was wrong or missing, what changed
(with the files or identifiers involved), and how it was checked. Upstream's own changes are not listed here.

## [main]

### On-screen controls on iPad with an idle keyboard or mouse
- Was: Auto on-screen controls never showed on an iPad Air (M3) without a controller: Auto turns them off whenever
  iPadOS reports a keyboard or mouse (`GCKeyboard.coalescedKeyboard`, `GCMouse.mice`), even one not in use.
- Now: on iPad a keyboard or mouse hides them only once it is used in the stream (a hardware key, a mouse move or
  click, a pointer click: `ControllerSupport keyboardOrMouseUsed`); each stream starts with the controls. iPhone
  (ignores them) and Apple TV are unchanged.
- Checked: unit tests; iOS, Mac and tvOS builds. On the iPad Air (M3) with nothing attached, Auto saw a mouse
  (`mouse CoreDevice touchscreenGesture; keyboard 0, mouse 1`, the Mac's developer connection) and now shows the
  full controls (confirmed in a stream).

### Native resolution and aspect ratio
- Was: only 720p, 1080p and 4K, all 16:9, so the iPad got black bars and the iPhone a narrower picture.
- Now: Resolution offers Native, Native ¾ and Native ½ at the device's own shape (`GLResolution`): iPad the whole
  screen, iPhone the landscape area beside the Dynamic Island (safe area), Mac the display's own pixels below the
  notch (CoreGraphics display modes; at most 3840 wide), plus the
  16:9 presets; each shows its size ("Native · 2360 × 1640"). Sizes are even; Native is worked out again before each
  stream (`GLResolution` key). The default bitrate follows the pixel count and frame rate (the away cap still applies).
  During a stream the Mac window keeps the stream's shape when resized (`GLSetWindowAspectRatio`, via the window's
  AppKit object), so the picture fills it; an iPad window or full screen keeps the stream size and fits the picture
  again (`StreamView layoutSubviews`).
- Checked: unit tests (`GLResolutionTests`); iOS, Mac and tvOS builds. Live to g1: iPhone 17 Pro 2250 × 1206, iPad
  Air 11" 2360 × 1640, MacBook Air 2560 × 1600: virtual display, capture and HEVC encoder at that size, Big Picture
  fills it; Mac window held 16:10 while resized mid-stream and resized freely after the stream.

### Send the away VPN to another device
- Was: the away VPN had to be typed or imported from a `.mobileconfig` on every device.
- Now: Settings → Away → Send to Another Device… shares the saved VPN, secrets and certificate included
  (`GLAwayVPN profileWithSecrets`, `GLVPNProfile mobileConfigData`), as a `.gamelinkvpn` file: GameLink's own type
  (`com.kgiann.gamelink.awayvpn`), not a `.mobileconfig` that iOS Settings would take. AirDrop on iPad drops it in
  Files; Share → GameLink there (or Import Configuration Profile) asks to add the VPN (`GLAwayVPNViewController offerImportOfFileAtURL:over:`); iOS still asks once per device to allow it. The
  file is deleted after sharing and after import, and Import Configuration Profile also accepts it.
- Checked: round-trip unit tests for each sign-in method; iOS, Mac and tvOS builds. Not yet tried on a device.

### Reconnect when the network changes mid-stream
- Was: the way to the host was picked once per connection, so Wi-Fi dropping at home ended the stream with an
  error, and coming home kept streaming over the VPN at the away bitrate.
- Now: `GLStreamWatch` watches the network during a stream (`nw_path_monitor`, 2 s to settle) and ends it to
  connect again over the new path when Wi-Fi drops at home (with an away VPN set up) or the home network comes
  back while on a VPN; a stream that breaks soon after a network change reconnects instead of showing its error.
  The host keeps the game running, so it resumes, and the reconnect sends `gamelinkDirectLaunch=1` so the host
  doesn't restart Big Picture or play its startup movie. At home GameLink's VPN now goes off straight away. At
  most 3 reconnects in 2 minutes.
- Checked: unit tests for the reconnect decision; iOS, Mac and tvOS builds. Not yet tried on a device.

### Home network only at home, GameLink's own VPN away
- Was: at home the iPhone sometimes sent the connection over cellular (when iOS judged Wi-Fi poor, `g1.lan` was
  looked up on cellular), and away from home the VPN had to be turned on by hand before connecting.
- Now: each connection first decides its path (`GLNetworkPath`: Wi-Fi/Ethernet on the host's subnet, a VPN, or
  neither). At home every request, the wake packet and the stream sockets are pinned to that interface
  (`allowsCellularAccess = NO`, `IP_BOUND_IF`, new `LiSetBoundInterface` in moonlight-common-c). Away, GameLink
  starts its own IKEv2 VPN (`GLAwayVPN`, Personal VPN entitlement, no on-demand rules), connects through it with
  1 KB packets and the away bitrate (default 8 Mbps), and stops it 30 s after the stream ends, when connecting
  fails or is cancelled, or when the app leaves the foreground. A VPN already up is used and left alone. Set up
  in Settings → Away (typed, or imported from a `.mobileconfig`); iPhone, iPad and Mac.
- Checked: unit tests for the path decision and profile import; iOS, Mac and tvOS builds, signed with the VPN
  entitlement. Tried on an iPhone: the VPN set up from Settings → Away connects and streams.

### Siri Remote trackpad and a compact keyboard on Apple TV
- Was: in mouse mode the Siri Remote moved the cursor in slow d-pad steps, and the Keyboard row opened tvOS's
  full-screen keyboard, hiding the stream.
- Now: in mouse mode the remote's touch surface is a trackpad (`RemoteNavInput trackpadMode`, `GLTrackpadStep`:
  slow strokes aim, fast ones cross the screen), a click anywhere is a left click and Back a right click. The Keyboard
  row shows a compact keyboard over the bottom of the stream (`GLKeyboardOverlay`), worked with the remote or a
  controller (X Backspace, Y Space, Start Return, Back closes); its keyboard-symbol key switches to tvOS's own keyboard
  (dictation, typing from an iPhone), which no longer shows a "0" that could not be deleted (the Backspace sentinel
  is now a zero-width space).
- Checked: unit tests for the trackpad speeds; tvOS, iOS and Mac builds; keyboard layout in the Apple TV simulator.
  Not yet tried on the Apple TV.

### No Windows key
- Was: Command on a Mac or iPad keyboard went to the host as the Windows key and opened the Start menu.
- Now: the Command keys and the Command modifier are never sent (`KeyboardSupport`), and the on-screen keyboard's
  bar has no Windows key button.
- Checked: builds; on the Mac against g1 (see the mouse mode entry).

### Mouse mode and keyboard, only when asked for
- Was: on the Mac the stream captured the pointer for the whole stream although the host ignored the mouse: the
  cursor vanished and only ⌃⌥⇧M, ⌃⌥⇧Q or ⌘Tab got it back. There was no way to use a cursor on the host at all.
- Now: no mouse input goes to the host and nothing is captured unless mouse mode is on (`GLMouseMode`,
  `GLMouseForwardingEnabled`). The stream menu's Mouse Mode row (and ⌃⌥⇧Z, Stream > Mouse Mode on the Mac) turns it
  on: the host shows its cursor (`/gamelink/action?id=pointer&state=on|off`), a mouse or trackpad drives it, and with a
  controller the left stick or d-pad moves it, the right stick scrolls, A clicks and B right-clicks. On the Mac it is on
  by itself while no controller is connected. A Keyboard row shows the system keyboard (iPhone, iPad, Apple TV). Only
  offered when the host has the pointer action.
- Holding Escape on a hardware keyboard opens the stream menu like holding Select (same hold time; a tap still
  reaches the host on release, Escape with a modifier or another key goes straight through; `StreamView
  escapeHoldTime`). The tips now say "hold Escape" instead of ⌃⌥⇧M, which still works.
- Checked: unit tests for the rules and stick speeds; iOS, Mac Catalyst and tvOS builds; on the Mac against g1
  (host 5104d9b1): on by itself without a controller, menu row and Stream > Mouse Mode turn g1's cursor on and off,
  the cursor follows the Mac pointer, typing reaches g1, holding Escape opens the menu (user). Not tried: iPhone, iPad, Apple TV.

### On-screen controls on iPhone
- Was: with no controller, an iPhone still showed no on-screen controls: it reports a mouse with none attached
  (a "CoreDevice touchscreenGesture" mouse from its developer connection to a Mac) and Moonlight's Auto mode hides the controls when a mouse is present.
- Now: on iPhone a mouse or keyboard no longer hides them (`ControllerSupport updateAutoOnScreenControlMode`, which
  now logs what it sees, and the launch's gamepad mask); iPad keeps the rule. The on-screen pad is announced to the
  host when the stream starts (`oscOwnsPad`), so the first taps work instead of only creating the host's pad. The stream menu's title is the running game or the app's own name.
- Checked: log from the user's iPhone 17 Pro ("controllers: none; keyboard 0, mouse 1", then level 3 with the fix);
  g1 created the pad at connect, before any tap; builds and tests.

### Asks before joining another device's stream
- Was: a second device connected straight into the stream another device was watching: the host gave it the same
  screen (at the first device's resolution and HDR) and the two devices' controllers got in each other's way.
- Now: before streaming, the app asks the host who is streaming (`/gamelink/status` clients); if another device is,
  "Already Streaming" names it and offers Take Over (when the host allows `take_over`: the host ends the other
  stream, the game keeps running, the display follows this device's resolution and HDR), Stream Here Too, or Cancel
  (`GLLaunchViewController checkOtherStreamsWithGeneration:`). The device taken over shows "Taken Over"
  (termination code 0x80474C01). A device's own cut-off stream is ended silently first (`own_stream`). Hosts that do
  not say (no status permission) stream as before.
- Checked: iOS, Mac Catalyst and tvOS builds; the question on the iPhone simulator. Not tried against two real devices.

### iPhone, iPad and Mac screens in GameLink's look
- Was: iPhone, iPad and Mac kept Moonlight's layout: the undimmed art with system-blue text buttons and a gear in
  the corner, pairing in an alert, Settings as a fixed-width page of segmented controls (cut off on iPhone in
  landscape), landscape only, no keyboard shortcuts. On the Mac the window stayed empty (the first connect was
  missed) and its first launch wanted access to ~/Documents; the stream had no way to cancel connecting or open the
  menu without a controller or touch. Some messages spoke of "your PC", GeForce Experience or Moonlight.
- Now: the Apple TV look adapted to touch, pointer and keyboard (`GLLaunchViewController`, `GLStyle`): dimmed art,
  centred state, capsule Connect/Cancel with the round Settings button, GameLink's pairing panel; Settings is an
  inset list over the blurred art with switches, pop-up menus and the bitrate slider, kept to a readable width
  (`GLConnectionSettingsViewController`); controller screens share the look. Hover on buttons and rows; Return
  connects, Escape cancels or closes Settings, ⌘, opens Settings; the stream's connecting screen has Cancel; Stream >
  Show Stream Menu (⌃⌥⇧M) and Disconnect (⌃⌥⇧Q) in the Mac menu bar and as iPad shortcuts. iPhone and iPad stay
  landscape and full screen. Mac: sandboxed
  (`GameLink-Mac.entitlements`), no title bar over the art, minimum window size, no document menus. Messages say
  "host"; the Help button to Moonlight's wiki is gone. tvOS looks the same.
- Checked: 84 tests; iOS, Mac Catalyst and tvOS builds; iPhone 17 and iPad Pro 11" simulators (both orientations,
  accessibility text size) and the Mac app, screen by screen; tvOS simulator screens pixel-identical before and
  after. Not tried: a real stream on iPhone, iPad or Mac, trackpad hover, the keyboard shortcuts during a stream.

### Controllers have names and a player order
- Was: two controllers of the same kind looked the same everywhere ("Pro Controller"); button mapping and host type
  were saved per model; player numbers followed connection order.
- Now: each physical controller has its own record (`GLControllerRegistry`, `GLControllerTracker`) with a name
  (starts as the name tvOS gives it), its own mapping and host type (old per-model settings are copied in), and a
  place in the player order. Settings > Controllers lists players and other controllers; a controller's screen has
  Name, Player Order, Identify (rumble, blinking player lights), This Is (fix a mix-up of two same-model pads) and
  Forget (`GLControllerDetailViewController`). Recognition uses Apple's private `persistentIdentifier`, which on the
  Apple TV holds the pad's Bluetooth address, so two pads of the same model are told apart; without it, by model. Streams give pads host slots
  in player order and the stream menu shows "Players: 1 8BitDo · 2 GameSir". The host is told each pad's id, name
  and Bluetooth address (`GET /gamelink/pads`, arrival waits up to 1 s; an older host ignores it).
- On tvOS the controller screens no longer draw a second (grey) highlight or act twice on A/B: the focus engine
  navigates and `GLControllerNavigator` only captures a pressed button; on the mapping screen A on a row asks for
  the button (`GLControllerRemapViewController`).
- Checked: 84 tests (15 new); tvOS, iOS and Mac Catalyst builds; tvOS simulator screens; on the Apple TV
  the 8BitDo's id is its Bluetooth address (GameSir not yet compared).

### Back cancels connecting on Apple TV
- Was: on the stream's connecting screen Back went to the host as B and the tip said to use Play/Pause; on the first
  screen Back left the app mid-connect; the connecting screen had its own older look.
- Now: Back (Menu on the remote, B on a controller) cancels at every stage: on the first screen while waking,
  pairing check and app list (same as Cancel), and on the stream's connecting screen and under the "Starting X"
  cover; the first screen then shows "Connection Cancelled". The tip says "Press Back to cancel" and how to open the
  menu in the stream. The stream's connecting screen uses the first screen's look (GLStyle), so the hand-over is
  seamless (`StreamFrameViewController cancelConnecting`, `StreamMenuOverlay launchCoverShown`). A stop while the
  stream is still asking the host to start the app (before the connection exists) now also stops it
  (`StreamManager _stopped`); before, the stream started anyway with no screen, and the next Connect aborted the app
  in `LiStartConnection` (crash on the Apple TV, 29 Nov). Connecting again within 30 s of such a cancel reuses the
  cancelled attempt's key (`StreamManager rememberKeyForReconnect`): g1 keeps the cancelled session pending for 10 s
  and ignores new launches meanwhile, so a new key failed with "Failed to decrypt RTSP response".
- Checked: simulator against an unreachable address (connecting screen, Back returns to "Connection Cancelled");
  iOS and Mac Catalyst builds; 69 tests.

### Simpler stream menu, with Exit to Home Screen
- Was: up to seven rows (Bring Back Big Picture always, Close Window and Force-Quit side by side, Sleep Host, Cancel
  Sleep); no way to leave for the Apple TV Home screen from the menu.
- Now: rows only when they would do something: Resume; Bring Back Big Picture when neither Big Picture nor a game is in
  front; one Quit Game row (the game when one runs) or Close Window (a non-Steam window otherwise); Exit to Home Screen
  on tvOS (like the TV button: the game keeps running, coming back reconnects); Disconnect. Confirming Quit Game or
  Close Window closes the menu; a failure shows as a banner over the stream. Sleep rows removed: the host sleeps by
  itself (`GLStreamMenuOverlay rowSpecs`, `streamMenuHostWillSleep` removed).
- Checked: simulator with sample host states (in a game, in Big Picture, launcher in front; Exit reaches Home); iOS and
  Mac Catalyst builds; 69 tests.

### Apple TV screens restyled
- Was: the first screen used oversized hand-picked text (76 pt state) over bright art, and its gear sat in the
  navigation bar with tvOS's rounded-rectangle bezel; Settings was a column of squashed full-width segmented
  controls that changed values while scrolling sideways; focused rows on the remap screen hid their values; each
  screen had its own background.
- Now: one place for fonts (tvOS text styles), colours, spacing and controls (`GameLink/GLStyle`). First screen:
  darkened art, GAMELINK label, Title 2 state, Connect capsule beside a round Settings button (white circle when
  focused), a Settings capsule while host or app is missing, "Press" instead of "Tap". Pairing shows the PIN large
  in GameLink's panel. Settings is a tvOS list grouped as Host, Video, Audio, Controllers, Stream, Top Shelf: a press
  flips On/Off or opens a checklist; same settings and storage. Settings and controller screens share a blurred
  art background; the stream menu and the "Starting X" cover use the shared styles. iOS and Mac keep their layouts
  (they share the tab names General/Controllers and the stream menu's text styles).
- Checked: Apple TV 4K simulator at 4K and 1080p (every screen through a temporary harness); iOS and Mac Catalyst
  builds.

### Siri Remote's A and B follow player 1's controller
- Was: with a controller reported as Nintendo holding player 1 (the 8BitDo), the remote's buttons merge into that
  controller's host pad, a Switch Pro. g1 has `gamelink_pad_swap_face_buttons = enabled`, so the host swapped the
  remote's A/B too: the click landed on the right-hand Switch A, which Steam reads by position as back, and Menu as
  confirm. The remote's own pad (Xbox, when no controller holds player 1) was fine.
- Now: while merged into player 1, the remote's click sends whatever player 1's button labelled A sends, and Menu what
  its B sends: the ABXY swap setting and the controller's remap included (`ControllerSupport findLabelFlagsFor:`,
  `mergedButtonFlagsFor:`, `Controller.labelAFlag`/`labelBFlag`). The A and B buttons are found from GameController's
  button symbols (`sfSymbolsName` a.circle, b.circle; the 8BitDo in Switch mode reports buttonA as a.circle, so
  Nintendo pads are mapped by label), else buttonA/buttonB. The host's pad kind, its face-button swap and Steam's
  layout settings then treat the remote like player 1, so changing any of them, or using another player 1
  controller, keeps the remote right as long as that controller's own labels are right. tvOS only; the log shows
  each controller's A/B flags and button symbols.
- Checked: tvOS build; tried by the user on the Apple TV against g1 with the 8BitDo as player 1 (its A/B remap
  still in place): the 8BitDo and the remote both confirm with A/click and go back with B/Menu.

### Siri Remote navigates Steam in the stream
- Was: on Apple TV the remote drove a host mouse, which g1 has disabled, so it did nothing in Big Picture.
- Now: the remote is an Xbox pad for the host: swipe or ring press = d-pad (one step per swipe, finger at the edge
  repeats), click = A, held click = Start, Menu/Back = B (no more double-press disconnect), Play/Pause tap = Xbox button
  (Steam's menu), Play/Pause held = stream menu with the hold ring, like Select on a controller. Its pad is reported as
  soon as the stream starts while no controller holds player 1, merges into player 1 otherwise, and is removed when a
  controller connects (`RemoteNavTracker`, `RemoteNavInput`, `ControllerSupport updateRemoteButtons:`). "Siri Remote
  as Controller" in settings, on by default. Needs the host's Xbox pad fix (gamelink-host `gamelink/xbox-pad-steam`).
- Checked: tvOS, iOS and Mac Catalyst build; `GameLinkTests/run-tests.sh` passes; tried by the user on the Apple TV
  against g1 (navigation, A/B, Steam menu, stream menu).

### Top Shelf on the Apple TV
- Was: GameLink's top-row tile was a static image; starting a particular game meant opening Big Picture first.
- Now: a Top Shelf extension (`GameLink TV Top Shelf`) shows the host's Steam games, the running game first: by default
  a carousel like the Apple TV app's (Steam hero art and logo placed as Steam does, Play or More Info), or posters
  (Settings > Top Shelf). It asks the host only while the row is shown and after a stream ends, and never
  wakes g1: a 1.5 s `/serverinfo` probe, then status, library and new art. Asleep, it shows the cached library with the
  last running game still first (App Group `group.com.kgiann.GameLink`; client identity in the keychain under that
  group). Picking a game opens `gamelink://game?appid=`; the app wakes the host, then continues the running game, or
  starts the stream and launches the game behind a "Starting X" cover, asking before it quits a different one. Without
  the `steam` feature or `steam_library` permission the row offers "Open GameLink" and the app says what is missing.
- Checked: tvOS (simulator and device), iOS and Mac Catalyst build; `GameLinkTests/run-tests.sh` passes; row checked in
  the Apple TV simulator against a fake host and by the user on the Apple TV against g1.
### Start-of-stream audio kept
- Was: the start of Steam Big Picture's intro on a plain connect was cut, for two reasons. The client threw away the
  first 500 ms of audio, a workaround for GFE hosts that buffer audio before the client is ready (GameLink starts
  capturing only after the client's audio ping, so this was live sound). And the Apple TV switched the TV into HDR
  only when the host reported HDR, right at stream start; the HDMI re-sync mutes the TV's audio outputs (optical to the
  Z-5500 included) for a second or two.
- Now: no initial drop when the host is Sunshine/GameLink (`IS_SUNSHINE()`), GFE unchanged
  (`moonlight-common-c/src/AudioStream.c` `AudioReceiveThreadProc`). On tvOS, `GLLaunchViewController` requests the
  stream's display mode (settings frame rate, last stream's HDR state, `GLLastStreamHdr` written by
  `StreamFrameViewController setHdrMode:`) as soon as connecting starts, and resets it if the connect fails or is
  cancelled, so the switch is over before the stream starts. moonlight-common-c, enet and X1Kit are now vendored as
  plain files instead of submodules pointing at the upstream repositories.
- Checked: on the Apple TV with the Z-5500 on optical, the intro now starts on time (from the second connect; the first
  only learns the HDR state). With AirPods the drop fix alone was enough. An inaudible keep-awake signal was tried and
  dropped: not needed. Side effect: the TV no longer blanks at stream start, so the host's Big Picture restart can
  show briefly (reported to the host session).

### In-stream host actions menu (hold Select)
- Was: the only in-stream control was the exit combo; force-quitting a game, bringing Big Picture back or sleeping g1
  needed the PC.
- Now: holding Select (default 1 s, "Hold Select for the Stream Menu" in settings, Off to disable) shows a filling ring,
  then opens a menu over the stream: Resume, Bring Back Big Picture, Close Window in Front, Force-Quit Game, Cancel
  Sleep, Sleep Host, Disconnect. Host items follow `GameLinkFeatures`/`GameLinkActions` from `/serverinfo` and call the
  host actions API (`GLHostActionsClient`, `HttpManager`); failures show in the menu. A lone Select press is held back
  and sent as a 100 ms tap on release; Select with any other button goes through at once (`SelectHoldTracker`,
  `ControllerSupport`). While open, controllers drive the menu and the host sees them released. Also opened by
  Play/Pause on the Siri Remote and the left-edge swipe on iPhone (both used to disconnect).
- Checked: iOS, tvOS and Mac Catalyst build; `GameLinkTests/run-tests.sh` passes; menu checked in the iPhone and
  Apple TV simulators with sample host answers. Not yet checked with real controllers or against g1.

### Controller type chosen per controller
- Was: the type reported to the host came only from detection, so a pad GameController could not identify was
  "unknown", and there was no way to make the host emulate a different controller.
- Now: each controller's remap screen has a "Report to Host As" row (Automatic, Nintendo, PlayStation, Xbox), saved per
  controller model in `GLControllerTypes` next to its button mapping and applied when the controller's arrival is
  reported. Detection moved from `ControllerSupport` into `ControllerButtonRemap` so the screen can show what
  Automatic resolves to. With the host's `gamepad = auto`, the type picks the emulated pad.
- Checked: GameLink and GameLink TV build. Not yet checked on a device.

### UIScene life cycle (launch crash on iOS 27)
- Was: GameLink trapped at launch on iOS 27 ("UIScene life cycle is required for apps built with this SDK"),
  because the app still used `UIMainStoryboardFile` and an app-delegate window.
- Now: `GameLink-Info.plist` and `GameLinkTV-Info.plist` declare a single-scene `UIApplicationSceneManifest`
  (`UISceneStoryboardFile` GameLink / GameLinkTV, delegate `GLSceneDelegate`) instead of `UIMainStoryboardFile`.
  `GLSceneDelegate` (in `GameLink/AppDelegate.m`, so no project file change) applies the dark style, hands the
  scene's window to `AppDelegate.window` for shared code that still reads it (tvOS display-mode switching in
  `StreamFrameViewController`, `keyWindow` users), and saves Core Data on `sceneDidEnterBackground:`.
  App-level notifications (`UIApplicationDidBecomeActive`, `DidEnterBackground`) are still posted, so
  `GLLaunchViewController`'s reconnect logic is unchanged.
- Checked: both targets build; GameLink launches on the iOS 27 simulator and survives a background/foreground
  cycle; GameLink TV launches on a tvOS 18.2 simulator (no tvOS 27 runtime installed). Needs a device check:
  stream start/stop and reconnect after backgrounding on iPhone and Apple TV, and HDR/frame-rate switching on
  Apple TV.

### Leave the host app running on disconnect (Plan v2, phase 0)
- Was: the client sent `/cancel` (quit host app) when the stream ended, when the app went to the background and
  when it terminated, so every disconnect killed the game on the host.
- Now: no automatic `/cancel`. `GLLaunchViewController` no longer calls it from `viewWillAppear:` or
  `applicationDidEnterBackground:`; the terminate observer and `quitHostAppAndWait:` are removed (there was no
  explicit "quit host app" button). Reconnecting resumes the running app: `StreamManager` sends `resume` when
  `/serverinfo` reports `_SERVER_BUSY`. The host is now responsible for ending abandoned sessions.
- Checked: GameLink and GameLink TV build; on an iOS 18.1 simulator the app launches and survives a
  background/foreground cycle. Needs a device test with g1: background the app mid-game, reopen, the game resumes.

### Controller quick wins (Plan v2, phase 2)
- Was: every pad that was not Xbox or PlayStation was reported as `LI_CTYPE_UNKNOWN`, so the host had to be forced
  to `gamepad = switch`. On iOS 14+ the on-screen controller was reported with type unknown and no buttons (its
  `else` was attached to the `@available` check). Every pad, not just player 1, was merged with the on-screen
  controller. The battery timer could be scheduled on a GCD thread with no run loop and never repeat. Arrival,
  battery and touch used the GCController index rather than the host slot. Disconnecting a pad that never got a
  slot cleared `1 << -1`.
- Now (`Limelight/Input/ControllerSupport.m`): `kControllerTypeTable` / `controllerTypeForStrings` map
  `productCategory` and `vendorName` substrings ("Switch", "Joy-Con", "Nintendo", "Pro Controller") to
  `LI_CTYPE_NINTENDO`, after the Xbox/DualShock/DualSense profile class checks; each pad logs
  `Controller detected: ... productCategory ... vendorName ... type`. `connectionEstablished` reports arrival for
  all pads under the stream lock (`reportControllerArrivalLocked:`) and retries every 500 ms up to 10 times
  (`reportPendingArrivals:`). The on-screen controller `else` now belongs to `if (controller)`. Only slot 0 is
  merged with the on-screen controller. `hostIndexForController:` is used for arrival, battery and touch. The
  battery timer runs on the main run loop, forces the first report and is invalidated on main. Disconnects of
  unassigned pads are ignored.
- Checked: both targets build; the type table passed a standalone test with Switch Pro, Joy-Con, Xbox, DualSense
  and unknown strings. Needs a device test with `gamepad = auto` on the host: 8BitDo Ultimate detected as Switch
  Pro with gyro and rumble, both pads present on the host at stream start without pressing a button, battery
  visible, unplug/replug mid-stream keeps the slot and battery, and the GameSir G8+ strings from the log added to
  the table if it is not detected as wanted.

### Launch screen and tvOS polish
- The launch icon stays up until the stream connects, and the launch screen and tvOS UI were tidied
  (`GameLinkLaunch.storyboard`, `GameLinkTVLaunch.storyboard`).
- The GameLink apps got their own version numbers.

### Quitting the host app and cancelling a connection
- The host app is quit when the stream ends, including when the user swipes the app away, and when the app enters
  the background or terminates (`GLLaunchViewController` `quitHostAppAndWait:`).
- The connecting stage can be cancelled.
- A stream menu and the removal of "close game" were tried and reverted.

### Stream settings and controller remapping
- All stream configuration settings are available (`GLConnectionSettingsViewController`); saving them was simplified
  and now shows on tvOS.
- Game controller buttons can be remapped (`GLControllerRemapViewController`, `ControllerButtonRemap`).
- The UI was made consistent between iOS and tvOS.

### GameLink targets
- A simplified one-host, one-app target, GameLink, was created on top of moonlight-ios, then a tvOS target,
  GameLink TV, with their own app icon.
- Streaming state is kept across app transitions: the app reconnects when it becomes active again.
