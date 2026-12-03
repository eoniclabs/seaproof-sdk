## 0.1.0-beta.3

- The panel stays readable over any app: the veil now dims and blurs the app while the
  conversation is open (clear again while pointing), the selected type chip is solid, surfaces are
  lifted a step in dark apps. The heading and the test mode tag are a flat label instead of
  button-like pills, with the tester sign-in as a text link. `SeaproofTheme.barrierColor` still
  replaces the dimming.

## 0.1.0-beta.2

- **Do it now** is offered only for the types the tester's group may use
  (`SeaproofTester.fastTrackTypes`, `canFastTrackType`). Older servers without the field keep
  offering it for every type but questions.

- "Powered by seaproof" at the bottom of the panel on plans that keep it (Free and Team), as the
  server says in whoami (`SeaproofController.showPoweredBy`). Opens seaproof.io with `url_launcher`.
  New optional texts `SeaproofStrings.poweredBy` and `opensInBrowser`; `SeaproofMark.waterOpacity`.
- Errors go to the new Errors page instead of the inbox, grouped by problem and linked to reports
  from the same app session (`SeaproofController.sessionId`). On by default for test keys;
  `SeaproofConfig.reportErrors` decides. `Seaproof.captureException` sends caught errors.
  `reportCrashes` is deprecated and turns on `reportErrors`.

## 0.1.0-beta.1

- Testers sign in from the panel's test strip with an e-mail code (test and staging keys
  only), and testers whose group may use the fast track get **Do it now**.
- First beta, for testing against Seaproof staging. Pass the deployment's address as
  `endpoint` in `SeaproofConfig`; without it the SDK uses https://api.seaproof.io.
- The feedback panel keeps its fields and send button above the software keyboard.
  Hide the keyboard with the header button, by tapping outside a field or by dragging the conversation.
- On iPhone and iPad, paste a copied screenshot into the report conversation and review it before sending.
- Feedback panel with screenshot and annotation, shake and floating-button
  triggers, keyboard shortcut on desktop, tester and production modes, masking of sensitive
  widgets, identified or anonymous reporters, contact consent and theming
  through `SeaproofTheme`. Texts in English and Swedish.
- Diagnostics: `debugPrint`/`print`, HTTP calls through `SeaproofHttpClient` (query values
  redacted, no bodies or headers), uncaught errors and the device model are recorded and
  attached to reports. Optional automatic crash reports (`reportCrashes`).
- Replies and ideas: users read the team's replies under "Your feedback" and answer, and vote
  on published ideas under "Ideas". A random reporter key per installation, kept in shared
  preferences or your own `SeaproofStorage`. `Seaproof.unreadReplies` and
  `Seaproof.checkReplies()` for badges.
- Screen recording of the app (masked, as an animated PNG), for testers by default
  (`allowScreenRecording`, `maxRecordingDuration`).
- Branding from the admin: the project's colour (when the app's `SeaproofTheme` sets none) and
  logo in the panel. `SeaproofProject.branding`, `SeaproofController.logo`,
  `useProjectBranding`.
- Conversations and votes across devices for verified users: `SeaproofUser.userHash`.
- Seaproof Assist, when the team turns it on: known problems and public ideas like the draft
  while the user writes ("same problem" links the report, ideas can be voted for), and up to
  two follow-up questions before sending. `SeaproofClient.assistSettings`, `suggest`,
  `review` (with a `conversationId` per draft, from `newConversationId`, so one draft counts as
  one Assist conversation); `FeedbackDraft.linkedTo`.
