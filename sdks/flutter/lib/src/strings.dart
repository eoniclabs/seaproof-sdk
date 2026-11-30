import 'package:flutter/widgets.dart';

import 'models.dart';
import 'pointing.dart';

/// The SDK's own texts. English and Swedish are built in; pick another language by
/// passing your own instance to [SeaproofHost.strings].
@immutable
class SeaproofStrings {
  /// Creates a set of texts. Every field is required so no language is half translated.
  const SeaproofStrings({
    required this.title,
    required this.typeLabels,
    required this.descriptionHint,
    required this.descriptionRequired,
    required this.emailLabel,
    required this.mayContact,
    required this.includeScreenshot,
    required this.markScreenshot,
    required this.send,
    required this.sending,
    required this.cancel,
    required this.close,
    required this.hideKeyboard,
    required this.thanks,
    required this.thanksDetail,
    required this.failed,
    required this.annotateTitle,
    required this.undo,
    required this.clear,
    required this.done,
    required this.openFeedback,
    required this.tabSend,
    required this.tabOwnFeedback,
    required this.tabIdeas,
    required this.statusLabels,
    required this.oneReply,
    required this.manyReplies,
    required this.newReply,
    required this.fromTeam,
    required this.fromYou,
    required this.reply,
    required this.back,
    required this.loadFailed,
    required this.suggestIdea,
    required this.voteFor,
    required this.removeVote,
    required this.recordScreen,
    required this.recordingNow,
    required this.stopRecording,
    required this.recordingAttached,
    required this.removeRecording,
    required this.suggestionsTitle,
    required this.similarIdeasTitle,
    required this.sameProblem,
    required this.sameAs,
    required this.notSameProblem,
    required this.questionsTitle,
    required this.questionsHint,
    required this.sendAsIs,
    required this.checking,
    required this.testMode,
    required this.greeting,
    required this.greetingTester,
    required this.savedShow,
    required this.savedBug,
    required this.savedIdea,
    required this.savedQuestion,
    required this.savedFeedback,
    required this.savedWithQuestion,
    required this.savedLinked,
    required this.addedMessage,
    required this.addedScreenshot,
    required this.addedRecording,
    required this.addFailed,
    required this.markOnScreen,
    required this.addHint,
    required this.screenshotLabel,
    required this.screenshotMarked,
    required this.removeScreenshot,
    required this.toolBox,
    required this.toolArrow,
    required this.toolPen,
    required this.toolHide,
    this.addEmail = 'Add e-mail',
    this.editEmail = 'Edit e-mail',
    this.closeChat = 'Close chat',
    this.applyScreenshotEdits = 'Save changes',
    this.attachments = 'Attachments',
    this.screenRecording = 'Screen recording',
    this.statusUpdates = const {},
    this.pasteScreenshot = 'Paste screenshot',
    this.pastedScreenshot = 'Pasted screenshot',
    this.noClipboardScreenshot = 'There is no screenshot to paste. Copy an image first.',
    this.pasteScreenshotFailed = 'The image could not be pasted. Try a smaller screenshot.',
    this.testerSignIn = 'Sign in as tester',
    this.testerSignOut = 'Sign out',
    this.testerNote =
        'Sign in with your own e-mail address, so the team knows who reported, even on a shared test account.',
    this.testerEmail = 'E-mail',
    this.testerCode = 'Code',
    this.testerSendCode = 'Send code',
    this.testerCodeSent = 'If {email} may test this app, a six-digit code is on its way.',
    this.testerSignInButton = 'Sign in',
    this.testerCodeFailed = 'That code did not work. Check it, or ask for a new one.',
    this.testerOtherAddress = 'Use another address',
    this.doItNow = 'Do it now',
    this.doItNowHint = "Small, clear changes go straight to the team's fast track.",
    this.savedPoint = 'Thanks, it is saved as #{number}. Can you show us where it happens?',
    this.showWhere = 'Show where',
    this.pointAgain = 'Point at more',
    this.addToReport = 'Add to the report',
    this.pointAtIt = 'Point at it',
    this.drawOnScreenshot = 'Draw on the screenshot',
    this.pointingNow = 'Pointing at the app',
    this.pointingHint = 'Tap where it happens. You can scroll.',
    this.pointingGuide =
        'Tap the app where it happens: I outline what is there and place a pin, and you can write what is wrong. You can scroll, drag a note aside if it covers something, and reach other screens from the + menu.',
    this.skip = 'Skip',
    this.noteHint = 'What is wrong here? (optional)',
    this.saveNote = 'Save the note',
    this.moveNote = 'Move the note',
    this.moveChat = 'Move the conversation',
    this.pinnedAsk = 'Got it: {label}. Now tell us what is wrong there.',
    this.pinnedWithNote = 'Got it: {label}. Send it as it is, or tell us more first.',
    this.pinnedSaved = 'Pinned to #{number}: {label}. Anything to add about it?',
    this.pin = 'Pin',
    this.spotOnScreen = 'a spot on the screen',
    this.onePin = '1 pin',
    this.manyPins = '{count} pins',
    this.sentWithMessage = 'Sent with your message',
    this.removePins = 'Remove the pins',
    this.anotherScreen = 'Go to another screen',
    this.awayWaiting = 'Your report is waiting',
    this.awayHint = 'Go to the screen, then point at it',
    this.pointHere = 'Point here',
    this.pinRoles = const {
      PinRole.button: 'Button',
      PinRole.link: 'Link',
      PinRole.field: 'Field',
      PinRole.heading: 'Heading',
      PinRole.image: 'Image',
      PinRole.checkbox: 'Checkbox',
      PinRole.option: 'Option',
      PinRole.toggle: 'Switch',
      PinRole.slider: 'Slider',
    },
    this.poweredBy = 'Powered by',
    this.opensInBrowser = 'Opens in the browser',
  });

  /// English.
  static const en = SeaproofStrings(
    title: 'Send feedback',
    typeLabels: {
      FeedbackType.bug: 'Something is wrong',
      FeedbackType.feedback: 'Feedback',
      FeedbackType.idea: 'Idea',
      FeedbackType.question: 'Question',
    },
    descriptionHint: 'What happened, or what would you like?',
    descriptionRequired: 'Please write a few words.',
    emailLabel: 'E-mail (optional)',
    mayContact: 'You may contact me about this',
    includeScreenshot: 'Attach a screenshot',
    markScreenshot: 'Mark up',
    send: 'Send',
    sending: 'Sending…',
    cancel: 'Cancel',
    close: 'Close',
    hideKeyboard: 'Hide keyboard',
    thanks: 'Thank you!',
    thanksDetail: 'Your feedback has been sent.',
    failed: 'It could not be sent. Check your connection and try again.',
    annotateTitle: 'Mark up the screenshot',
    undo: 'Undo',
    clear: 'Clear',
    done: 'Done',
    openFeedback: 'Send feedback',
    tabSend: 'Send',
    tabOwnFeedback: 'Your feedback',
    tabIdeas: 'Ideas',
    statusLabels: {
      PublicStatus.received: 'Received',
      PublicStatus.underReview: 'Under review',
      PublicStatus.inProgress: 'In progress',
      PublicStatus.done: 'Done',
      PublicStatus.closed: 'Closed',
    },
    statusUpdates: {
      PublicStatus.received: 'Your report was reopened.',
      PublicStatus.underReview: 'The team is reviewing your report.',
      PublicStatus.inProgress: 'The team is working on your report.',
      PublicStatus.done: 'The team marked your report as resolved.',
      PublicStatus.closed: 'The team closed your report.',
    },
    oneReply: '1 reply',
    manyReplies: '{count} replies',
    newReply: 'New reply',
    fromTeam: 'Team',
    fromYou: 'You',
    reply: 'Reply',
    back: 'Back',
    loadFailed: 'It could not be loaded. Check your connection and try again.',
    suggestIdea: 'Suggest an idea',
    voteFor: 'Vote for {title}, {count} votes',
    removeVote: 'Remove vote for {title}, {count} votes',
    recordScreen: 'Record the screen',
    recordingNow: 'Recording',
    stopRecording: 'Stop',
    recordingAttached: 'Screen recording, {duration}',
    removeRecording: 'Remove',
    suggestionsTitle: 'The team may already know about this',
    similarIdeasTitle: 'Similar ideas',
    sameProblem: 'Same for me',
    sameAs: 'Same as',
    notSameProblem: 'Not the same problem',
    questionsTitle: 'A little more would help the team',
    questionsHint: 'Add it to your text above, or send it as it is.',
    sendAsIs: 'Send as it is',
    checking: 'Checking…',
    testMode: 'Test mode',
    greeting: 'Hi! What would you like to tell us?',
    greetingTester: "What did you find? Describe it and send. A screenshot and the app's logs come along.",
    savedShow: 'Report #{number} was sent. You can add more details here.',
    savedBug: 'Report #{number} was sent. You can add more details here.',
    savedIdea: 'Thanks for the idea, the team has it as #{number}. What would it help you do?',
    savedQuestion: 'Thanks! The team answers here, and you find it under Your feedback (#{number}).',
    savedFeedback: 'Thanks for telling us, it is saved as #{number}. Anything to add?',
    savedWithQuestion: 'Thanks, it is saved as #{number}. {question}',
    savedLinked:
        'Thanks! It is linked to the problem the team already knows about (#{number}). You will see updates under Your feedback.',
    addedMessage: 'Added to #{number}.',
    addedScreenshot: 'The screenshot is attached to #{number}.',
    addedRecording: 'The recording is attached to #{number}.',
    addFailed: 'It could not be added. Check your connection and try again.',
    markOnScreen: 'Mark up screenshot',
    addHint: 'Add something…',
    screenshotLabel: 'Screenshot',
    screenshotMarked: 'Screenshot, marked up',
    removeScreenshot: 'Remove the screenshot',
    toolBox: 'Circle',
    toolArrow: 'Arrow',
    toolPen: 'Draw',
    toolHide: 'Hide',
  );

  /// Swedish.
  static const sv = SeaproofStrings(
    title: 'Skicka feedback',
    typeLabels: {
      FeedbackType.bug: 'Något är fel',
      FeedbackType.feedback: 'Synpunkt',
      FeedbackType.idea: 'Förslag',
      FeedbackType.question: 'Fråga',
    },
    descriptionHint: 'Vad hände, eller vad önskar du?',
    descriptionRequired: 'Skriv några ord.',
    emailLabel: 'E-post (valfritt)',
    addEmail: 'Lägg till e-post',
    editEmail: 'Ändra e-post',
    closeChat: 'Stäng chatten',
    applyScreenshotEdits: 'Spara ändringar',
    attachments: 'Bilagor',
    screenRecording: 'Skärminspelning',
    mayContact: 'Ni får kontakta mig om detta',
    includeScreenshot: 'Bifoga skärmbild',
    markScreenshot: 'Markera',
    send: 'Skicka',
    sending: 'Skickar…',
    cancel: 'Avbryt',
    close: 'Stäng',
    hideKeyboard: 'Dölj tangentbord',
    thanks: 'Tack!',
    thanksDetail: 'Din feedback är skickad.',
    failed: 'Det gick inte att skicka. Kontrollera anslutningen och försök igen.',
    annotateTitle: 'Markera på skärmbilden',
    undo: 'Ångra',
    clear: 'Rensa',
    done: 'Klar',
    openFeedback: 'Skicka feedback',
    tabSend: 'Skicka',
    tabOwnFeedback: 'Din feedback',
    tabIdeas: 'Idéer',
    statusLabels: {
      PublicStatus.received: 'Mottagen',
      PublicStatus.underReview: 'Under granskning',
      PublicStatus.inProgress: 'På gång',
      PublicStatus.done: 'Klar',
      PublicStatus.closed: 'Avslutad',
    },
    statusUpdates: {
      PublicStatus.received: 'Din rapport har öppnats igen.',
      PublicStatus.underReview: 'Teamet granskar din rapport.',
      PublicStatus.inProgress: 'Teamet arbetar med din rapport.',
      PublicStatus.done: 'Teamet har markerat din rapport som löst.',
      PublicStatus.closed: 'Teamet har avslutat din rapport.',
    },
    oneReply: '1 svar',
    manyReplies: '{count} svar',
    newReply: 'Nytt svar',
    fromTeam: 'Teamet',
    fromYou: 'Du',
    reply: 'Svara',
    back: 'Tillbaka',
    loadFailed: 'Det gick inte att hämta. Kontrollera anslutningen och försök igen.',
    suggestIdea: 'Föreslå en idé',
    voteFor: 'Rösta på {title}, {count} röster',
    removeVote: 'Ta bort rösten på {title}, {count} röster',
    recordScreen: 'Spela in skärmen',
    recordingNow: 'Spelar in',
    stopRecording: 'Stoppa',
    recordingAttached: 'Skärminspelning, {duration}',
    removeRecording: 'Ta bort',
    suggestionsTitle: 'Teamet kanske redan känner till det här',
    similarIdeasTitle: 'Liknande idéer',
    sameProblem: 'Samma för mig',
    sameAs: 'Samma som',
    notSameProblem: 'Inte samma problem',
    questionsTitle: 'Lite mer skulle hjälpa teamet',
    questionsHint: 'Skriv det i texten ovan, eller skicka som det är.',
    sendAsIs: 'Skicka som det är',
    checking: 'Kollar…',
    testMode: 'Testläge',
    greeting: 'Hej! Vad vill du berätta?',
    greetingTester: 'Vad hittade du? Beskriv det och skicka. Skärmbild och appens loggar följer med.',
    savedShow: 'Rapport #{number} är skickad. Du kan lägga till fler detaljer här.',
    savedBug: 'Rapport #{number} är skickad. Du kan lägga till fler detaljer här.',
    savedIdea: 'Tack för idén, teamet har den som #{number}. Vad skulle den hjälpa dig med?',
    savedQuestion: 'Tack! Teamet svarar här, och du hittar det under Din feedback (#{number}).',
    savedFeedback: 'Tack för att du berättar, det är sparat som #{number}. Något att lägga till?',
    savedWithQuestion: 'Tack, det är sparat som #{number}. {question}',
    savedLinked:
        'Tack! Det är kopplat till problemet som teamet redan känner till (#{number}). Du ser uppdateringar under Din feedback.',
    addedMessage: 'Tillagt i #{number}.',
    addedScreenshot: 'Skärmbilden är bifogad till #{number}.',
    addedRecording: 'Inspelningen är bifogad till #{number}.',
    addFailed: 'Det gick inte att lägga till. Kontrollera anslutningen och försök igen.',
    markOnScreen: 'Markera skärmbild',
    addHint: 'Lägg till något…',
    screenshotLabel: 'Skärmbild',
    screenshotMarked: 'Skärmbild, markerad',
    removeScreenshot: 'Ta bort skärmbilden',
    toolBox: 'Ring in',
    toolArrow: 'Pil',
    toolPen: 'Rita',
    toolHide: 'Dölj',
    pasteScreenshot: 'Klistra in skärmbild',
    pastedScreenshot: 'Inklistrad skärmbild',
    noClipboardScreenshot: 'Det finns ingen skärmbild att klistra in. Kopiera en bild först.',
    pasteScreenshotFailed: 'Bilden gick inte att klistra in. Prova med en mindre skärmbild.',
    testerSignIn: 'Logga in som testare',
    testerSignOut: 'Logga ut',
    testerNote: 'Logga in med din egen e-postadress, så vet teamet vem som rapporterade, även på ett delat testkonto.',
    testerEmail: 'E-post',
    testerCode: 'Kod',
    testerSendCode: 'Skicka kod',
    testerCodeSent: 'Om {email} får testa appen är en sexsiffrig kod på väg.',
    testerSignInButton: 'Logga in',
    testerCodeFailed: 'Koden fungerade inte. Kontrollera den, eller be om en ny.',
    testerOtherAddress: 'Använd en annan adress',
    doItNow: 'Gör direkt',
    doItNowHint: 'Små, tydliga ändringar går direkt till teamets snabbspår.',
    savedPoint: 'Tack, det är sparat som #{number}. Kan du visa var det händer?',
    showWhere: 'Visa var',
    pointAgain: 'Peka på mer',
    addToReport: 'Lägg till i rapporten',
    pointAtIt: 'Peka på det',
    drawOnScreenshot: 'Rita på skärmbilden',
    pointingNow: 'Pekar i appen',
    pointingHint: 'Tryck där det händer. Du kan scrolla.',
    pointingGuide:
        'Tryck i appen där det händer: jag ringar in det som finns där och sätter en nål, och du kan skriva vad som är fel. Du kan scrolla, dra undan kommentaren om den skymmer något och nå andra vyer från plusmenyn.',
    skip: 'Hoppa över',
    noteHint: 'Vad är fel här? (valfritt)',
    saveNote: 'Spara kommentaren',
    moveNote: 'Flytta kommentaren',
    moveChat: 'Flytta chatten',
    pinnedAsk: 'Uppfattat: {label}. Berätta nu vad som är fel där.',
    pinnedWithNote: 'Uppfattat: {label}. Skicka som det är, eller berätta mer först.',
    pinnedSaved: 'Nålen är tillagd i #{number}: {label}. Något mer om det?',
    pin: 'Nål',
    spotOnScreen: 'en plats på skärmen',
    onePin: '1 nål',
    manyPins: '{count} nålar',
    sentWithMessage: 'Skickas med ditt meddelande',
    removePins: 'Ta bort nålarna',
    anotherScreen: 'Gå till en annan vy',
    awayWaiting: 'Din rapport väntar',
    awayHint: 'Gå till vyn och peka sedan ut det',
    pointHere: 'Peka här',
    pinRoles: {
      PinRole.button: 'Knapp',
      PinRole.link: 'Länk',
      PinRole.field: 'Fält',
      PinRole.heading: 'Rubrik',
      PinRole.image: 'Bild',
      PinRole.checkbox: 'Kryssruta',
      PinRole.option: 'Alternativ',
      PinRole.toggle: 'Reglage',
      PinRole.slider: 'Skjutreglage',
    },
    poweredBy: 'Drivs av',
    opensInBrowser: 'Öppnas i webbläsaren',
  );

  /// The built-in texts for [locale]: Swedish for `sv`, English otherwise.
  static SeaproofStrings forLocale(Locale? locale) => locale?.languageCode == 'sv' ? sv : en;

  /// Panel heading.
  final String title;

  /// Label per feedback type.
  final Map<FeedbackType, String> typeLabels;

  /// Placeholder in the description field.
  final String descriptionHint;

  /// Shown when the description is empty.
  final String descriptionRequired;

  /// Label of the optional e-mail field.
  final String emailLabel;

  /// Opens the e-mail field.
  final String addEmail;

  /// Opens the e-mail field when it already has an address.
  final String editEmail;

  /// Consent checkbox.
  final String mayContact;

  /// Screenshot toggle.
  final String includeScreenshot;

  /// Button that opens the annotation view.
  final String markScreenshot;

  /// Send button.
  final String send;

  /// Send button while sending.
  final String sending;

  /// Cancel button.
  final String cancel;

  /// Close button.
  final String close;

  /// Dismisses the keyboard without closing the panel or losing the draft.
  final String hideKeyboard;

  /// Success heading.
  final String thanks;

  /// Success text.
  final String thanksDetail;

  /// Error text when sending fails.
  final String failed;

  /// Annotation view heading.
  final String annotateTitle;

  /// Undo the last stroke.
  final String undo;

  /// Remove all strokes.
  final String clear;

  /// Finish annotating.
  final String done;

  /// Closes the conversation after the report has been sent.
  final String closeChat;

  /// Applies the edits made to a screenshot.
  final String applyScreenshotEdits;

  /// Heading for attachments in a submitted conversation.
  final String attachments;

  /// Label for a saved screen recording.
  final String screenRecording;

  /// Reporter-facing messages for public status changes.
  final Map<PublicStatus, String> statusUpdates;

  /// Text for a status entry in the conversation.
  String statusUpdate(PublicStatus status) => statusUpdates[status] ?? statusLabels[status]!;

  /// Tooltip and semantics label of the floating button and [SeaproofFeedbackButton].
  final String openFeedback;

  /// Tab with the form.
  final String tabSend;

  /// Tab with the user's own feedback and the team's replies.
  final String tabOwnFeedback;

  /// Tab with the published ideas.
  final String tabIdeas;

  /// Label per status, as the user sees it.
  final Map<PublicStatus, String> statusLabels;

  /// Reply count of one.
  final String oneReply;

  /// Reply count; `{count}` is replaced.
  final String manyReplies;

  /// Marks an item with a reply the user has not read.
  final String newReply;

  /// Author of the team's messages.
  final String fromTeam;

  /// Author of the user's own messages.
  final String fromYou;

  /// Label of the answer field.
  final String reply;

  /// Back from a conversation to the list.
  final String back;

  /// Shown when the list or a conversation cannot be loaded.
  final String loadFailed;

  /// Opens the form with the idea type.
  final String suggestIdea;

  /// Semantics label of the vote button; `{title}` and `{count}` are replaced.
  final String voteFor;

  /// Semantics label of the button that takes a vote back; `{title}` and `{count}` are replaced.
  final String removeVote;

  /// Starts a screen recording from the panel.
  final String recordScreen;

  /// Shown, with the time, while recording.
  final String recordingNow;

  /// Stops the recording.
  final String stopRecording;

  /// Describes the attached recording; `{duration}` is replaced, for example with 0:12.
  final String recordingAttached;

  /// Removes the attached recording.
  final String removeRecording;

  /// Heading over known problems like the draft.
  final String suggestionsTitle;

  /// Heading over public ideas like the draft.
  final String similarIdeasTitle;

  /// Links the report to a known problem.
  final String sameProblem;

  /// Shown before the title of the linked known problem.
  final String sameAs;

  /// Removes the link to a known problem.
  final String notSameProblem;

  /// Heading over the follow-up questions.
  final String questionsTitle;

  /// Under the follow-up questions.
  final String questionsHint;

  /// Send button once follow-up questions are shown.
  final String sendAsIs;

  /// Send button while the draft is checked for follow-up questions.
  final String checking;

  /// Shown to testers at the top of the panel.
  final String testMode;

  /// The first line in the conversation, for end users.
  final String greeting;

  /// The first line in the conversation, for testers.
  final String greetingTester;

  /// After a bug is saved, when it can be shown; `{number}` is replaced.
  final String savedShow;

  /// After a bug is saved; `{number}` is replaced.
  final String savedBug;

  /// After an idea is saved; `{number}` is replaced.
  final String savedIdea;

  /// After a question is saved; `{number}` is replaced.
  final String savedQuestion;

  /// After feedback is saved; `{number}` is replaced.
  final String savedFeedback;

  /// After a report is saved, with Seaproof Assist's first question; `{number}` and `{question}` are replaced.
  final String savedWithQuestion;

  /// After a report is linked to a known problem; `{number}` is replaced.
  final String savedLinked;

  /// After a later message is added; `{number}` is replaced.
  final String addedMessage;

  /// After a screenshot is added; `{number}` is replaced.
  final String addedScreenshot;

  /// After a recording is added; `{number}` is replaced.
  final String addedRecording;

  /// When a later message or file could not be added.
  final String addFailed;

  /// Opens the screenshot to mark it up.
  final String markOnScreen;

  /// Placeholder in the message field once the report is saved.
  final String addHint;

  /// The screenshot waiting to be sent, or sent.
  final String screenshotLabel;

  /// A marked-up screenshot.
  final String screenshotMarked;

  /// Removes the screenshot waiting to be sent.
  final String removeScreenshot;

  /// Annotation tool: a box around something.
  final String toolBox;

  /// Annotation tool: an arrow.
  final String toolArrow;

  /// Annotation tool: free drawing.
  final String toolPen;

  /// Annotation tool: hides something private.
  final String toolHide;

  /// Reads a screenshot from the clipboard at the reporter's request.
  final String pasteScreenshot;

  /// Label for an attachment pasted into the draft.
  final String pastedScreenshot;

  /// Shown when there is no image on the clipboard.
  final String noClipboardScreenshot;

  /// Shown when the image could not be read or is too large to attach.
  final String pasteScreenshotFailed;

  /// Test strip action that opens the tester sign-in (test and staging keys only).
  final String testerSignIn;

  /// Test strip action that ends the tester session.
  final String testerSignOut;

  /// Explains why a tester signs in with their own address.
  final String testerNote;

  /// Label of the tester's e-mail field.
  final String testerEmail;

  /// Label of the six-digit code field.
  final String testerCode;

  /// Button that e-mails a sign-in code.
  final String testerSendCode;

  /// Shown after a code was requested; `{email}` is the address.
  final String testerCodeSent;

  /// Button that signs in with the code.
  final String testerSignInButton;

  /// Shown when the code was wrong or expired.
  final String testerCodeFailed;

  /// Goes back to the e-mail step.
  final String testerOtherAddress;

  /// Switch that asks for the fast track (signed-in testers whose group may use it).
  final String doItNow;

  /// Explains [doItNow].
  final String doItNowHint;

  /// Before the Seaproof wordmark at the bottom of the panel, on plans that show it.
  final String poweredBy;

  /// Read by screen readers for links that leave the app.
  final String opensInBrowser;

  /// [recordingAttached] for [duration].
  String recordingLabel(Duration duration) => recordingAttached.replaceAll('{duration}', formatDuration(duration));

  /// Minutes and seconds, such as 0:07.
  static String formatDuration(Duration duration) =>
      '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';

  /// [oneReply] or [manyReplies] for [count].
  String replies(int count) => count == 1 ? oneReply : manyReplies.replaceAll('{count}', '$count');

  /// [voteFor] or [removeVote] for [idea].
  String voteLabel(PublicIdea idea) =>
      (idea.voted ? removeVote : voteFor).replaceAll('{title}', idea.title).replaceAll('{count}', '${idea.votes}');

  /// After the first message about a problem: an offer to point at it (ADR 0039).
  final String savedPoint;

  /// Quick reply that starts pointing at the app.
  final String showWhere;

  /// Quick reply that places another pin.
  final String pointAgain;

  /// The plus button in the input row.
  final String addToReport;

  /// Plus menu: point at the app.
  final String pointAtIt;

  /// Plus menu: draw on the screenshot.
  final String drawOnScreenshot;

  /// The input row while pointing.
  final String pointingNow;

  /// What to do while pointing.
  final String pointingHint;

  /// What to do while pointing, the first time a tester points.
  final String pointingGuide;

  /// Leaves pointing, or a pin without a note.
  final String skip;

  /// The note field at a new pin.
  final String noteHint;

  /// Keeps the note at a pin.
  final String saveNote;

  /// Drags a note aside.
  final String moveNote;

  /// Drags the conversation aside.
  final String moveChat;

  /// After a pin, before the report is saved. `{label}` is what it points at.
  final String pinnedAsk;

  /// After a pin with a note, before the report is saved.
  final String pinnedWithNote;

  /// After a pin is added to the saved report.
  final String pinnedSaved;

  /// The word for a pin, as in "Pin 1".
  final String pin;

  /// What a pin points at when there is no element there.
  final String spotOnScreen;

  /// The count of pins waiting to be sent: one.
  final String onePin;

  /// The count of pins waiting to be sent: `{count}`.
  final String manyPins;

  /// Pins go out with the first message.
  final String sentWithMessage;

  /// Takes back the pins before the report is sent.
  final String removePins;

  /// Plus menu: sets the conversation aside to use the app and reach another screen.
  final String anotherScreen;

  /// The bar while the user goes to another screen.
  final String awayWaiting;

  /// What to do while away, beside [awayWaiting].
  final String awayHint;

  /// Back from another screen, straight to pointing.
  final String pointHere;

  /// Element roles, as in `Button "Pay"`.
  final Map<PinRole, String> pinRoles;

  /// [onePin] or [manyPins] for [count].
  String pins(int count) => count == 1 ? onePin : manyPins.replaceAll('{count}', '$count');

  /// [template] with `{number}` and `{question}` filled in.
  static String fill(String template, {int? number, String? question}) =>
      template.replaceAll('{number}', number == null ? '' : '$number').replaceAll('{question}', question ?? '');
}
