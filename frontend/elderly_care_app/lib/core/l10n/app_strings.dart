import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The languages a user can pick (Settings / Edit Profile). Codes match the backend's
/// `preferredLanguage` values (users.types.ts SUPPORTED_LANGUAGES) and the voice language packs.
const appLanguages = <({String code, String label})>[
  (code: 'en', label: 'English'),
  (code: 'hi', label: 'हिन्दी (Hindi)'),
];

/// The display name of a language code; unknown codes fall back to English.
String languageLabel(String code) => appLanguages.firstWhere((l) => l.code == code, orElse: () => appLanguages.first).label;

/// The locale the whole app runs in for a stored language code (unknown → English).
Locale appLocaleFor(String? code) => Locale(appLanguages.any((l) => l.code == code) ? code! : 'en');

/// Hand-written UI strings for the elder-facing screens, in English and Hindi.
///
/// Scope (Phase 15): navigation, Home, Emergency/SOS, the voice assistant, today's schedule,
/// the medicine list, Profile / Edit Profile / Settings and the care-team screens. Detailed
/// screens (medicine safety, wearables, games, forms for adding medicines) are still English.
///
/// Use `AppStrings.of(context)`. Without the delegate (e.g. an isolated widget test) it
/// returns English, so nothing breaks.
abstract class AppStrings {
  const AppStrings();

  static AppStrings of(BuildContext context) => Localizations.of<AppStrings>(context, AppStrings) ?? const EnStrings();
  static AppStrings forLanguage(String code) => code == 'hi' ? const HiStrings() : const EnStrings();
  static const LocalizationsDelegate<AppStrings> delegate = _AppStringsDelegate();
  static final supportedLocales = [for (final l in appLanguages) Locale(l.code)];

  String get localeName;

  // --- Common ---
  String get cancel;
  String get save;
  String get close;
  String get call;
  String get edit;
  String get remove;
  String get couldNotOpenPhone;

  // --- Navigation ---
  String get navHome;
  String get navMedicines;
  String get navFamily;
  String get navProfile;
  String get navElders;
  String get navAlerts;
  String get navNotices;

  // --- Elder home ---
  String goodDay(String name);
  String get talk;
  String get talkSubtitle;
  String get talkSemantics;
  String medicinesHeader(int count, {required bool dueNow});
  String seeFullSchedule(int taken, int total);
  String get emergency;
  String get playGame;
  String get weekActivity;
  String get myCareTeam;
  String get allCaughtUp;
  String get takeNow;
  String get nextMedicine;
  String tomorrowAt(String time);
  String availableAt(String when);
  String get takeMedicine;
  String get takeMedicineLate;
  String get lateDoseHint;

  // --- Emergency / SOS ---
  String get emergencySosTitle;
  String get sosConfirmMessage;
  String get sosConfirmLabel;
  String get caregiversAlerted;
  String get couldNotSendTitle;
  String get couldNotSendMessage;
  String get callAContact;
  String get imOkNowTitle;
  String get imOkMessage;
  String get imOk;
  String get emergencyContacts;
  String get sosIdlePrompt;
  String get sosIdleFooter;
  String get caregiverResponding;
  String get caregiversNotified;
  String get emergencyActive;
  String get callForHelp;
  String get noEmergencyContacts;

  // --- Voice ---
  String get voiceAssistant;
  String get didntCatch;
  String get tapMic;
  List<String> get voiceExamples;
  String get youSaid;
  String get voiceListening;
  String get voiceThinking;
  String get voiceSpeaking;
  String get voiceIdlePrompt;
  String get voiceFollowUp;
  String get voiceStop;
  String get voiceRepeat;
  String get voiceYes;
  String get voiceNo;
  String get voiceTypeInstead;
  String get voiceTypeHint;
  String get voiceSend;
  String get voiceNewChat;
  String get voiceMicDenied;
  String get voiceUnavailable;
  String get voiceNetworkError;
  String get voiceTryThese;
  String get voicePrivacyNote;
  List<String> get voiceSuggestions;
  List<String> get voiceCaregiverSuggestions;
  String get assistantSubtitle;
  String get assistantOpen;
  String get assistantNamaste;
  String get assistantGreeting;
  String get quickMedicine;
  String get quickHealth;
  String get quickBookings;
  String get quickMore;
  String get assistantTapWave;
  String get assistantTapWaveHint;
  String get assistantTypeMessage;
  String get voiceTapToSend;
  String get assistantInfoTitle;
  String get assistantInfoBody;
  String get askMedicineInfo;
  String get askHealthSummary;
  String get askBookings;
  String get askWhoMissed;
  String get askEldersSummary;

  // --- Family calls & chat ---
  String get familyConnect;
  String get familyConnectSubtitle;
  String get voiceCall;
  String get videoCall;
  String get chat;
  String get recentCalls;
  String get noFamilyToContact;
  String get noCallsYet;
  String get typeMessage;
  String get noMessagesYet;
  String get incomingVoiceCall;
  String get incomingVideoCall;
  String get accept;
  String get decline;
  String get endCall;
  String get mute;
  String get unmute;
  String get cameraOn;
  String get cameraOff;
  String get switchCamera;
  String get speaker;
  String get calling;
  String get connectingCall;
  String get reconnecting;
  String get online;
  String get offline;
  String get missedCall;
  String callConfirm(String name, {required bool video});

  // --- Messages ---
  String get messagesTitle;
  String get searchMessagesHint;
  String get filterAll;
  String get filterCaregivers;
  String get filterElders;
  String get filterSupport;
  String get sathiAssistant;
  String get sathiAssistantSubtitle;
  String get supportNote;
  String get people;
  String get noSearchResults;
  String get today;
  String get yesterday;
  String get typingNow;
  String get loadOlderMessages;
  String get attach;
  String get attachPhoto;
  String get attachCamera;
  String get attachVideo;
  String get attachFile;
  String get shareCareUpdate;
  String get recordVoiceMessage;
  String get sendVoiceMessage;
  String get cancelRecording;
  String get recordingNow;
  String get micDeniedForVoice;
  String get kindPhoto;
  String get kindVideo;
  String get kindVoice;
  String get kindFile;
  String get kindCard;
  String fileTooLarge(int mb);
  String get sendingNow;
  String get messageNotSent;
  String get openAttachment;
  String get play;
  String get pause;
  String get couldNotLoadFile;
  String get cardMedicationReminder;
  String get cardSafetyAlert;
  String get cardHealthUpdate;
  String get cardNotFound;
  String get cardNotShared;
  String get cardNoData;
  String stepsCount(int n);
  String heartRateBpm(int bpm);
  String sleepDuration(int minutes);
  String get nothingToShare;
  String get healthSharingOffHint;
  String newMessageFrom(String name);
  String get liveUpdatesPaused;
  String severityLabel(String severity);
  String get captionHint;
  String get demoDataLabel;

  // --- Today's schedule & medicines ---
  String get todaysSchedule;
  String get noMedsToday;
  String get noMedsTodayHint;
  String cachedScheduleNotice(String? savedAt);
  String canMarkFrom(String time);
  String get lateTakingNow;
  String get take;
  String get skip;
  String get statusTakenLate;
  String get statusTaken;
  String get statusSkipped;
  String get statusMissed;
  String get statusDue;
  String get statusUpcoming;
  String get myMedicines;
  String get medicineSafety;
  String get addMedicine;
  String get noMedicinesYet;
  String get noMedicinesHint;
  String get safetyCheckTitle;
  String get safetyCheckSubtitle;

  // --- Profile / settings ---
  String get roleElder;
  String get roleCaregiver;
  String get account;
  String get email;
  String get phone;
  String get notAdded;
  String get language;
  String get preferences;
  String get settings;
  String get settingsSubtitle;
  String get editProfile;
  String get fullName;
  String get phoneOptional;
  String get nameRequired;
  String get invalidPhone;
  String get invalidPhone10;
  String get profileSaved;
  String get emailCannotChange;
  String get chooseLanguage;
  String get languageNote;
  String get languageUpdated;
  String get logOut;
  String get logOutConfirmTitle;
  String get logOutConfirmMessage;
  String get missedDoseAlerts;
  String get missedDoseAlertsSubtitle;

  // --- My Profile ---
  String get myProfile;
  String get myProfileSubtitle;
  String get elderAccount;
  String get caregiverAccount;
  String memberSince(String date);
  String get signedInSecurely;
  String get addPhoto;
  String get changePhoto;
  String get chooseFromGallery;
  String get takePhoto;
  String get removePhoto;
  String get photoUpdated;
  String get photoRemoved;
  String get uploadingPhoto;
  String profilePhotoOf(String name);
  String get couldNotOpenPhotos;
  String get unsupportedPhoto;
  String get profileRefreshFailed;
  String get tryAgain;
  String get viewAll;
  String get quickActions;
  String get statActiveMedicines;
  String get statTakenToday;
  String get statTaken30Days;
  String get statFamilyCaregivers;
  String get statEldersLinked;
  String get statActiveAlerts;
  String get statUnreadNotices;
  String get statPendingInvites;
  String get statNoData;
  String get statCouldNotLoad;
  String get eldersInYourCare;
  String get noEldersLinked;
  String get openCareTeam;
  String get linked;
  String get actionTodaysMedicinesSubtitle;
  String get actionMessagesSubtitle;
  String get actionEmergencyContactsSubtitle;
  String get healthData;
  String get healthDataSubtitle;
  String get notifications;
  String get notificationsSubtitle;
  String get emergencyAlerts;
  String get emergencyAlertsSubtitle;
  String get eldersAndInvites;
  String get eldersAndInvitesSubtitle;
  String get familyAndCaregivers;
  String get familyAndCaregiversSubtitle;
  String get healthProfile;
  String get healthProfileSubtitle;
  String get needHelp;
  String get needHelpSubtitle;
  String get getHelp;
  String get talkToSathi;
  String get talkToSathiSubtitle;
  String get messageFamily;
  String get emergencySosSubtitle;

  // --- Care team (Find Care) ---
  String get careProviders;
  String serviceLabel(String type);
  String get all;
  String get noProvidersElder;
  String noProvidersCaregiver(String elderName);
  String get noProvidersOfType;
  String visits(String schedule);
  String addedBy(String name);
  String get familyManagesList;
  String get careProvidersDisclaimer;
  String get addProvider;
  String get editProvider;
  String get serviceType;
  String get providerName;
  String get providerPhone;
  String get whatsAppHint;
  String get organizationOptional;
  String get visitTimesOptional;
  String get visitTimesHint;
  String get notesOptional;
  String get removeProviderTitle;
  String removeProviderMessage(String name);
  String get providerSaved;
  String providerRemoved(String name);

  // --- Health Tracker ---
  String get healthTrackerTitle;
  String get healthTrackerSubtitle;
  String get addRecord;
  String get viewProfile;
  String ageYears(int n);
  String get vitalBloodPressure;
  String get vitalBloodSugar;
  String get vitalHeartRate;
  String get vitalTemperature;
  String get vitalBloodOxygen;
  String get noReadingYet;
  String get sourceManual;
  String get sourceWatch;
  String get sourceDemo;
  String get healthTrends;
  String get last7Days;
  String get last30Days;
  String get noTrendData;
  String get trendTapHint;
  String get systolicShort;
  String get diastolicShort;
  String get dailyAverage;
  String get medicationReminders;
  String get statusPending;
  String get markAsTaken;
  String get skipThisDose;
  String get doseUpdated;
  String get recentHealthLogs;
  String get allHealthLogs;
  String get noHealthLogs;
  String get loadMore;
  String get deleteReading;
  String get deleteReadingTitle;
  String get deleteReadingMessage;
  String get readingSaved;
  String get readingUpdated;
  String get readingDeleted;
  String get addReadingTitle;
  String get editReadingTitle;
  String get readingType;
  String valueIn(String unit);
  String get topNumber;
  String get bottomNumber;
  String get measuredAt;
  String get enterANumber;
  String get savingReading;
  String addedByName(String name);
  String get fromDeviceReadOnly;
  String get valuesAsRecorded;
  String get smartwatch;
  String get watchSteps;
  String get watchSleep;
  String get watchWalking;
  String get watchNotConnected;
  String get watchNotConnectedCaregiver;
  String get watchNoData;
  String get connectWatch;
  String get manageWatch;
  String get loadDemoWatch;
  String get seeExample;
  String get exitExample;
  String get exampleNote;
  String lastSyncedAt(String when);
  String get notSharedTitle;
  String notSharedMessage(String name);
  String get couldNotLoadHealth;
  String get noLovedOneLinked;
  String get chooseLovedOne;
  String get yourLovedOne;
  String get moreOptions;
  String get justNow;
  String get futureTimeNotAllowed;
  String get temperatureRangeF;
}

@immutable
class EnStrings extends AppStrings {
  const EnStrings();

  @override
  String get localeName => 'en';

  @override
  String get cancel => 'Cancel';
  @override
  String get save => 'Save';
  @override
  String get close => 'Close';
  @override
  String get call => 'Call';
  @override
  String get edit => 'Edit';
  @override
  String get remove => 'Remove';
  @override
  String get couldNotOpenPhone => 'Could not open the phone app on this device.';

  @override
  String get navHome => 'Home';
  @override
  String get navMedicines => 'Medicines';
  @override
  String get navFamily => 'Family';
  @override
  String get navProfile => 'Profile';
  @override
  String get navElders => 'Elders';
  @override
  String get navAlerts => 'Alerts';
  @override
  String get navNotices => 'Notices';

  @override
  String goodDay(String name) => 'Good day, $name';
  @override
  String get talk => 'Talk';
  @override
  String get talkSubtitle => 'Ask about medicines or call family';
  @override
  String get talkSemantics => 'Talk. Ask about your medicines or call your family.';
  @override
  String medicinesHeader(int count, {required bool dueNow}) => '$count medicines ${dueNow ? 'to take now' : 'coming up'}';
  @override
  String seeFullSchedule(int taken, int total) => "See today's full schedule ($taken/$total taken)";
  @override
  String get emergency => 'Emergency';
  @override
  String get playGame => 'Play Game';
  @override
  String get weekActivity => 'See this week’s activity';
  @override
  String get myCareTeam => 'My care team';
  @override
  String get allCaughtUp => 'All caught up! No medicines due right now.';
  @override
  String get takeNow => 'Take Now';
  @override
  String get nextMedicine => 'Next Medicine';
  @override
  String tomorrowAt(String time) => 'Tomorrow, $time';
  @override
  String availableAt(String when) => 'Available at $when';
  @override
  String get takeMedicine => 'Take Medicine';
  @override
  String get takeMedicineLate => 'Take Medicine (late)';
  @override
  String get lateDoseHint => 'You are late for this dose. It will be recorded as taken late.';

  @override
  String get emergencySosTitle => 'Emergency SOS';
  @override
  String get sosConfirmMessage => 'This will alert your caregivers right away and let you call your emergency contacts. Continue?';
  @override
  String get sosConfirmLabel => 'Yes, I need help';
  @override
  String get caregiversAlerted => 'Your caregivers have been alerted.';
  @override
  String get couldNotSendTitle => 'Could Not Send Alert';
  @override
  String get couldNotSendMessage =>
      'We could not reach the server, so your caregivers have NOT been notified. Please call one of your emergency contacts directly right now.';
  @override
  String get callAContact => 'Call a Contact';
  @override
  String get imOkNowTitle => "I'm OK Now";
  @override
  String get imOkMessage => 'This lets your caregivers know the emergency is over.';
  @override
  String get imOk => "I'm OK";
  @override
  String get emergencyContacts => 'Emergency Contacts';
  @override
  String get sosIdlePrompt => 'If you need help right now, press the button below.';
  @override
  String get sosIdleFooter => 'Your caregivers will be alerted after you confirm.';
  @override
  String get caregiverResponding => 'A caregiver has seen this and is responding.';
  @override
  String get caregiversNotified => 'Your caregivers have been notified.';
  @override
  String get emergencyActive => 'Emergency Active';
  @override
  String get callForHelp => 'Call for Help';
  @override
  String get noEmergencyContacts => 'No emergency contacts added yet.';

  @override
  String get voiceAssistant => 'Voice Assistant';
  @override
  String get didntCatch => "I didn't catch that. Please try again, or use the screen instead.";
  @override
  String get tapMic => 'Tap the microphone and speak';
  @override
  List<String> get voiceExamples => const [
    "Try saying: 'Did I take my medicine?'",
    "Try saying: 'What medicine do I take?'",
    "Try saying: 'How am I doing this week?'",
    "Try saying: 'Call my daughter'",
  ];
  @override
  String get youSaid => 'You said';
  @override
  String get voiceListening => 'Listening…';
  @override
  String get voiceThinking => 'Thinking…';
  @override
  String get voiceSpeaking => 'Speaking…';
  @override
  String get voiceIdlePrompt => 'Tap the microphone and speak';
  @override
  String get voiceFollowUp => 'Waiting for your answer';
  @override
  String get voiceStop => 'Stop';
  @override
  String get voiceRepeat => 'Repeat';
  @override
  String get voiceYes => 'Yes';
  @override
  String get voiceNo => 'No';
  @override
  String get voiceTypeInstead => 'Type instead';
  @override
  String get voiceTypeHint => 'Type what you want to say';
  @override
  String get voiceSend => 'Send';
  @override
  String get voiceNewChat => 'Start over';
  @override
  String get voiceMicDenied => 'Sathi cannot use the microphone. Please allow microphone access in your phone settings, or type instead.';
  @override
  String get voiceUnavailable => 'Speech recognition is not available on this device. You can type instead.';
  @override
  String get voiceNetworkError => 'Speech recognition needs the internet. Please check your connection and try again.';
  @override
  String get voiceTryThese => 'You can say';
  @override
  String get voicePrivacyNote => 'The microphone only listens after you tap it. Your voice may be sent securely to our speech partner, Sarvam AI, to be understood. Sathi does not keep the recording.';
  @override
  List<String> get voiceSuggestions => const [
    'Did I take my medicine today?',
    'What medicines do I take?',
    'How many steps did I walk today?',
    'Call my daughter',
    'Open games',
    'Show my medicine safety',
    'What is my blood pressure?',
    'Find a caregiver',
    'Show my messages',
    'What can you do?',
  ];

  @override
  String get assistantSubtitle => 'Your Elder Care Assistant';
  @override
  String get assistantOpen => 'Ask SathiAI';
  @override
  String get assistantNamaste => 'Namaste! 👋';
  @override
  String get assistantGreeting => 'How can I help you today?';
  @override
  String get quickMedicine => 'Medicine information';
  @override
  String get quickHealth => 'Health check';
  @override
  String get quickBookings => 'My bookings';
  @override
  String get quickMore => 'More services';
  @override
  String get assistantTapWave => 'Tap the wave to speak';
  @override
  String get assistantTapWaveHint => 'Ask about medicines, health, bookings or elder care support.';
  @override
  String get assistantTypeMessage => 'Type your message...';
  @override
  String get voiceTapToSend => 'Tap again when you have finished';
  @override
  String get assistantInfoTitle => 'About SathiAI';
  @override
  String get assistantInfoBody => 'Talk or type in English, Hindi or a mix of both. SathiAI can tell you about your medicines and health, read your bookings, open screens, and call or message your family after you say yes. Answers come from AI and can be wrong. SathiAI is not a doctor. In an emergency press SOS or call 112.';
  @override
  String get askMedicineInfo => 'Tell me about my medicine';
  @override
  String get askHealthSummary => 'How is my health?';
  @override
  String get askBookings => 'My bookings';
  @override
  String get askWhoMissed => 'Who missed a dose today?';
  @override
  String get askEldersSummary => 'Give me a summary';
  @override
  List<String> get voiceCaregiverSuggestions => const [
    'Give me a summary',
    'Who missed a dose today?',
    'Any unresolved safety alerts?',
    'Show my mother\'s health',
    'Find a caregiver',
    'Show my messages',
    'What can you do?',
  ];

  @override
  String get familyConnect => 'Family Calls & Chat';
  @override
  String get familyConnectSubtitle => 'Call, video call or message your family';
  @override
  String get voiceCall => 'Call';
  @override
  String get videoCall => 'Video';
  @override
  String get chat => 'Chat';
  @override
  String get recentCalls => 'Recent calls';
  @override
  String get noFamilyToContact => 'No family members yet. Once a family link is accepted, you can call and message each other here.';
  @override
  String get noCallsYet => 'No calls yet.';
  @override
  String get typeMessage => 'Type a message';
  @override
  String get noMessagesYet => 'No messages yet. Say hello!';
  @override
  String get incomingVoiceCall => 'Incoming call';
  @override
  String get incomingVideoCall => 'Incoming video call';
  @override
  String get accept => 'Accept';
  @override
  String get decline => 'Decline';
  @override
  String get endCall => 'End call';
  @override
  String get mute => 'Mute';
  @override
  String get unmute => 'Unmute';
  @override
  String get cameraOn => 'Camera on';
  @override
  String get cameraOff => 'Camera off';
  @override
  String get switchCamera => 'Flip';
  @override
  String get speaker => 'Speaker';
  @override
  String get calling => 'Calling…';
  @override
  String get connectingCall => 'Connecting…';
  @override
  String get reconnecting => 'Reconnecting…';
  @override
  String get online => 'Online';
  @override
  String get offline => 'Offline';
  @override
  String get missedCall => 'Missed call';
  @override
  String callConfirm(String name, {required bool video}) => video ? 'Start a video call with $name?' : 'Call $name?';

  @override
  String get messagesTitle => 'Messages';
  @override
  String get searchMessagesHint => 'Search people and messages';
  @override
  String get filterAll => 'All';
  @override
  String get filterCaregivers => 'Caregivers';
  @override
  String get filterElders => 'Elders';
  @override
  String get filterSupport => 'Support';
  @override
  String get sathiAssistant => 'Sathi Assistant';
  @override
  String get sathiAssistantSubtitle => 'Ask for help any time, by voice';
  @override
  String get supportNote => 'There is no live support team in the app yet. Sathi Assistant can help with your medicines, reminders and calling your family.';
  @override
  String get people => 'People';
  @override
  String get noSearchResults => 'Nothing found';
  @override
  String get today => 'Today';
  @override
  String get yesterday => 'Yesterday';
  @override
  String get typingNow => 'typing…';
  @override
  String get loadOlderMessages => 'Show earlier messages';
  @override
  String get attach => 'Attach';
  @override
  String get attachPhoto => 'Photo';
  @override
  String get attachCamera => 'Take a photo';
  @override
  String get attachVideo => 'Video';
  @override
  String get attachFile => 'Document';
  @override
  String get shareCareUpdate => 'Share a care update';
  @override
  String get recordVoiceMessage => 'Record a voice message';
  @override
  String get sendVoiceMessage => 'Send voice message';
  @override
  String get cancelRecording => 'Cancel recording';
  @override
  String get recordingNow => 'Recording…';
  @override
  String get micDeniedForVoice => 'Please allow the microphone to record a voice message.';
  @override
  String get kindPhoto => 'Photo';
  @override
  String get kindVideo => 'Video';
  @override
  String get kindVoice => 'Voice message';
  @override
  String get kindFile => 'File';
  @override
  String get kindCard => 'Care update';
  @override
  String fileTooLarge(int mb) => 'That file is too large. The limit is $mb MB.';
  @override
  String get sendingNow => 'Sending…';
  @override
  String get messageNotSent => 'The message could not be sent. Please try again.';
  @override
  String get openAttachment => 'Open';
  @override
  String get play => 'Play';
  @override
  String get pause => 'Pause';
  @override
  String get couldNotLoadFile => 'This file could not be opened.';
  @override
  String get cardMedicationReminder => 'Medication reminder';
  @override
  String get cardSafetyAlert => 'Medication safety alert';
  @override
  String get cardHealthUpdate => "Today's health";
  @override
  String get cardNotFound => 'This is no longer available.';
  @override
  String get cardNotShared => 'Health data sharing is turned off.';
  @override
  String get cardNoData => 'No readings yet today.';
  @override
  String stepsCount(int n) => '$n steps';
  @override
  String heartRateBpm(int bpm) => 'Heart rate $bpm bpm';
  @override
  String sleepDuration(int minutes) => 'Sleep ${minutes ~/ 60} h ${minutes % 60} min';
  @override
  String get nothingToShare => 'There is nothing to share right now.';
  @override
  String get healthSharingOffHint => 'Health updates can be shared once health data sharing is turned on in Wearables.';
  @override
  String newMessageFrom(String name) => 'New message from $name';
  @override
  String get liveUpdatesPaused => 'Reconnecting… new messages may be delayed.';
  @override
  String severityLabel(String severity) => switch (severity) {
    'URGENT' => 'Urgent',
    'WARNING' => 'Warning',
    _ => 'For your information',
  };
  @override
  String get captionHint => 'Add a message (optional)';
  @override
  String get demoDataLabel => 'Demo data';

  @override
  String get todaysSchedule => "Today's Schedule";
  @override
  String get noMedsToday => 'No medicines scheduled for today.';
  @override
  String get noMedsTodayHint => 'Medicines you add with a schedule will show up here each day.';
  @override
  String cachedScheduleNotice(String? savedAt) =>
      "Showing saved schedule from before you went offline${savedAt == null ? '' : ' (saved $savedAt)'}. Pull down to refresh once you're back online.";
  @override
  String canMarkFrom(String time) => 'You can mark this from $time.';
  @override
  String get lateTakingNow => 'Late. Taking it now is recorded as taken late.';
  @override
  String get take => 'Take';
  @override
  String get skip => 'Skip';
  @override
  String get statusTakenLate => 'Taken late';
  @override
  String get statusTaken => 'Taken';
  @override
  String get statusSkipped => 'Skipped';
  @override
  String get statusMissed => 'Missed';
  @override
  String get statusDue => 'Due';
  @override
  String get statusUpcoming => 'Upcoming';
  @override
  String get myMedicines => 'My Medicines';
  @override
  String get medicineSafety => 'Medicine safety';
  @override
  String get addMedicine => 'Add Medicine';
  @override
  String get noMedicinesYet => 'No medicines yet';
  @override
  String get noMedicinesHint => 'Tap "Add Medicine" to get started.';
  @override
  String get safetyCheckTitle => 'Medicine safety check';
  @override
  String get safetyCheckSubtitle => 'Concerns, side effects and health details';

  @override
  String get roleElder => 'Elder';
  @override
  String get roleCaregiver => 'Caregiver';
  @override
  String get account => 'Account';
  @override
  String get email => 'Email';
  @override
  String get phone => 'Phone';
  @override
  String get notAdded => 'Not added';
  @override
  String get language => 'Language';
  @override
  String get preferences => 'Preferences';
  @override
  String get settings => 'Settings';
  @override
  String get settingsSubtitle => 'Alerts, language and sign out';
  @override
  String get editProfile => 'Edit Profile';
  @override
  String get fullName => 'Full name';
  @override
  String get phoneOptional => 'Phone number (optional)';
  @override
  String get nameRequired => 'Please enter your name';
  @override
  String get invalidPhone => 'Enter a valid phone number';
  @override
  String get invalidPhone10 => 'Enter a 10-digit mobile number';
  @override
  String get profileSaved => 'Profile saved';
  @override
  String get emailCannotChange => "Your email can't be changed here.";
  @override
  String get chooseLanguage => 'Choose language';
  @override
  String get languageNote => 'Changes the main screens and the voice assistant. Some detailed screens are still in English.';
  @override
  String get languageUpdated => 'Language updated';
  @override
  String get logOut => 'Log Out';
  @override
  String get logOutConfirmTitle => 'Log Out?';
  @override
  String get logOutConfirmMessage => 'You will need to log in again to use the app.';
  @override
  String get missedDoseAlerts => 'Missed dose alerts';
  @override
  String get missedDoseAlertsSubtitle => 'Get notified when a linked elder misses a scheduled dose.';

  @override
  String get myProfile => 'My Profile';
  @override
  String get myProfileSubtitle => 'Your account, care and preferences';
  @override
  String get elderAccount => 'Elder account';
  @override
  String get caregiverAccount => 'Caregiver account';
  @override
  String memberSince(String date) => 'Member since $date';
  @override
  String get signedInSecurely => 'Signed in securely';
  @override
  String get addPhoto => 'Add photo';
  @override
  String get changePhoto => 'Change photo';
  @override
  String get chooseFromGallery => 'Choose from gallery';
  @override
  String get takePhoto => 'Take a photo';
  @override
  String get removePhoto => 'Remove photo';
  @override
  String get photoUpdated => 'Photo updated';
  @override
  String get photoRemoved => 'Photo removed';
  @override
  String get uploadingPhoto => 'Saving your photo…';
  @override
  String profilePhotoOf(String name) => 'Profile photo of $name';
  @override
  String get couldNotOpenPhotos => 'Could not open your photos. Please check the app permission and try again.';
  @override
  String get unsupportedPhoto => 'Please choose a JPEG, PNG or WebP photo.';
  @override
  String get profileRefreshFailed => 'Could not refresh your profile. Showing your saved details.';
  @override
  String get tryAgain => 'Try again';
  @override
  String get viewAll => 'View all';
  @override
  String get quickActions => 'Quick actions';
  @override
  String get statActiveMedicines => 'Active medicines';
  @override
  String get statTakenToday => 'Taken today';
  @override
  String get statTaken30Days => 'Taken (30 days)';
  @override
  String get statFamilyCaregivers => 'Family caregivers';
  @override
  String get statEldersLinked => 'Elders linked';
  @override
  String get statActiveAlerts => 'Active alerts';
  @override
  String get statUnreadNotices => 'Unread notices';
  @override
  String get statPendingInvites => 'Pending invites';
  @override
  String get statNoData => 'No doses yet';
  @override
  String get statCouldNotLoad => 'Could not load. Tap to try again.';
  @override
  String get eldersInYourCare => 'Elders in your care';
  @override
  String get noEldersLinked => 'No elders linked yet. Invite an elder from the Elders tab to see their care here.';
  @override
  String get openCareTeam => 'Open care team';
  @override
  String get linked => 'Linked';
  @override
  String get actionTodaysMedicinesSubtitle => 'Your schedule for today';
  @override
  String get actionMessagesSubtitle => 'Chat or call your family';
  @override
  String get actionEmergencyContactsSubtitle => 'Who we call in an emergency';
  @override
  String get healthData => 'Health data';
  @override
  String get healthDataSubtitle => 'Steps, heart rate and more';
  @override
  String get notifications => 'Notifications';
  @override
  String get notificationsSubtitle => 'Missed doses and updates';
  @override
  String get emergencyAlerts => 'Emergency alerts';
  @override
  String get emergencyAlertsSubtitle => 'SOS from your elders';
  @override
  String get eldersAndInvites => 'Elders & invites';
  @override
  String get eldersAndInvitesSubtitle => 'Manage family links';
  @override
  String get familyAndCaregivers => 'Family & caregivers';
  @override
  String get familyAndCaregiversSubtitle => 'Who can see your care';
  @override
  String get healthProfile => 'Health profile';
  @override
  String get healthProfileSubtitle => 'Allergies, kidney and liver health';
  @override
  String get needHelp => 'Need help?';
  @override
  String get needHelpSubtitle => 'Sathi and your family are here for you.';
  @override
  String get getHelp => 'Get help';
  @override
  String get talkToSathi => 'Talk to Sathi';
  @override
  String get talkToSathiSubtitle => 'Ask the voice assistant anything';
  @override
  String get messageFamily => 'Message your family';
  @override
  String get emergencySosSubtitle => 'Alert your family right away';

  @override
  String get careProviders => 'Care Providers';
  @override
  String serviceLabel(String type) => switch (type) {
    'NURSING' => 'Nursing care',
    'ELDER_CARE' => 'Elder care',
    'PHYSIOTHERAPY' => 'Physiotherapy',
    'COMPANION' => 'Companion care',
    _ => 'Other',
  };
  @override
  String get all => 'All';
  @override
  String get noProvidersElder => 'No care providers saved yet. Your family can add the nurses, physios and helpers you use.';
  @override
  String noProvidersCaregiver(String elderName) =>
      'No care providers saved for $elderName yet. Add the nurses, physios and helpers they already use, so the family can reach them in one tap.';
  @override
  String get noProvidersOfType => 'No providers of this type saved yet.';
  @override
  String visits(String schedule) => 'Visits: $schedule';
  @override
  String addedBy(String name) => 'Added by $name';
  @override
  String get familyManagesList => 'Your family keeps this list up to date.';
  @override
  String get careProvidersDisclaimer =>
      'SathiAI does not recommend, verify or book providers. This list only has people your family added.';
  @override
  String get addProvider => 'Add care provider';
  @override
  String get editProvider => 'Edit care provider';
  @override
  String get serviceType => 'Type of care';
  @override
  String get providerName => 'Name';
  @override
  String get providerPhone => 'Phone number';
  @override
  String get whatsAppHint => 'Include the country code (e.g. +91) to enable WhatsApp.';
  @override
  String get organizationOptional => 'Agency or clinic (optional)';
  @override
  String get visitTimesOptional => 'Visit times (optional)';
  @override
  String get visitTimesHint => 'e.g. Mon, Wed, Fri at 10 am';
  @override
  String get notesOptional => 'Notes (optional)';
  @override
  String get removeProviderTitle => 'Remove care provider?';
  @override
  String removeProviderMessage(String name) => 'Remove $name from this list?';
  @override
  String get providerSaved => 'Care provider saved';
  @override
  String providerRemoved(String name) => '$name removed';

  // --- Health Tracker ---
  @override
  String get healthTrackerTitle => 'Health Tracker';
  @override
  String get healthTrackerSubtitle => 'Readings, trends and medicines in one place';
  @override
  String get addRecord => 'Add Record';
  @override
  String get viewProfile => 'View Profile';
  @override
  String ageYears(int n) => 'Age $n';
  @override
  String get vitalBloodPressure => 'Blood Pressure';
  @override
  String get vitalBloodSugar => 'Blood Sugar';
  @override
  String get vitalHeartRate => 'Heart Rate';
  @override
  String get vitalTemperature => 'Temperature';
  @override
  String get vitalBloodOxygen => 'Blood Oxygen (SpO2)';
  @override
  String get noReadingYet => 'No reading yet';
  @override
  String get sourceManual => 'Manual';
  @override
  String get sourceWatch => 'Watch';
  @override
  String get sourceDemo => 'Demo';
  @override
  String get healthTrends => 'Health Trends';
  @override
  String get last7Days => 'Last 7 Days';
  @override
  String get last30Days => 'Last 30 Days';
  @override
  String get noTrendData => 'No readings in this period yet.';
  @override
  String get trendTapHint => 'Tap or drag on the graph to see a day. Days without readings are left blank.';
  @override
  String get systolicShort => 'Systolic';
  @override
  String get diastolicShort => 'Diastolic';
  @override
  String get dailyAverage => 'Daily average';
  @override
  String get medicationReminders => 'Medication Reminders';
  @override
  String get statusPending => 'Pending';
  @override
  String get markAsTaken => 'Mark as taken';
  @override
  String get skipThisDose => 'Skip this dose';
  @override
  String get doseUpdated => 'Medicine updated';
  @override
  String get recentHealthLogs => 'Recent Health Logs';
  @override
  String get allHealthLogs => 'All Health Logs';
  @override
  String get noHealthLogs => 'No readings recorded yet. Tap Add Record to write one down.';
  @override
  String get loadMore => 'Load more';
  @override
  String get deleteReading => 'Delete';
  @override
  String get deleteReadingTitle => 'Delete this reading?';
  @override
  String get deleteReadingMessage => 'It will be removed from the health record for everyone in the family.';
  @override
  String get readingSaved => 'Reading saved';
  @override
  String get readingUpdated => 'Reading updated';
  @override
  String get readingDeleted => 'Reading deleted';
  @override
  String get addReadingTitle => 'Add a reading';
  @override
  String get editReadingTitle => 'Edit reading';
  @override
  String get readingType => 'What did you measure?';
  @override
  String valueIn(String unit) => 'Value ($unit)';
  @override
  String get topNumber => 'Top number (systolic)';
  @override
  String get bottomNumber => 'Bottom number (diastolic)';
  @override
  String get measuredAt => 'When was it measured?';
  @override
  String get enterANumber => 'Please enter a number.';
  @override
  String get savingReading => 'Saving…';
  @override
  String addedByName(String name) => 'Added by $name';
  @override
  String get fromDeviceReadOnly => 'From a device — cannot be edited here';
  @override
  String get valuesAsRecorded => 'Values are shown exactly as recorded. Please ask a doctor what they mean for you.';
  @override
  String get smartwatch => 'Smartwatch';
  @override
  String get watchSteps => 'Steps';
  @override
  String get watchSleep => 'Sleep';
  @override
  String get watchWalking => 'Walking';
  @override
  String get watchNotConnected => 'No smartwatch connected. Readings can still be added by hand.';
  @override
  String get watchNotConnectedCaregiver => 'No smartwatch connected yet.';
  @override
  String get watchNoData => 'The watch has not sent these readings yet.';
  @override
  String get connectWatch => 'Connect a watch';
  @override
  String get manageWatch => 'Watch details';
  @override
  String get loadDemoWatch => 'Load demo watch data';
  @override
  String get seeExample => 'See an example';
  @override
  String get exitExample => 'Back to real readings';
  @override
  String get exampleNote => 'This is a made-up example to show what the page looks like. It is not saved and describes nobody.';
  @override
  String lastSyncedAt(String when) => 'Last synced $when';
  @override
  String get notSharedTitle => 'Health readings are not shared';
  @override
  String notSharedMessage(String name) => '$name has not chosen to share health readings with family yet. They can turn it on in Wearables.';
  @override
  String get couldNotLoadHealth => 'Could not load health readings.';
  @override
  String get noLovedOneLinked => 'Link with a loved one to see their health readings.';
  @override
  String get chooseLovedOne => 'Choose a loved one';
  @override
  String get yourLovedOne => 'Your loved one';
  @override
  String get moreOptions => 'More options';
  @override
  String get justNow => 'Just now';
  @override
  String get futureTimeNotAllowed => 'The time of the reading cannot be in the future.';
  @override
  String get temperatureRangeF => 'Please check the value. It should be between 86 and 113 °F.';
}

@immutable
class HiStrings extends AppStrings {
  const HiStrings();

  @override
  String get localeName => 'hi';

  @override
  String get cancel => 'रद्द करें';
  @override
  String get save => 'सहेजें';
  @override
  String get close => 'बंद करें';
  @override
  String get call => 'कॉल करें';
  @override
  String get edit => 'बदलें';
  @override
  String get remove => 'हटाएँ';
  @override
  String get couldNotOpenPhone => 'इस डिवाइस पर फ़ोन ऐप नहीं खुल सका।';

  @override
  String get navHome => 'होम';
  @override
  String get navMedicines => 'दवाइयाँ';
  @override
  String get navFamily => 'परिवार';
  @override
  String get navProfile => 'प्रोफ़ाइल';
  @override
  String get navElders => 'बुज़ुर्ग';
  @override
  String get navAlerts => 'अलर्ट';
  @override
  String get navNotices => 'सूचनाएँ';

  @override
  String goodDay(String name) => 'नमस्ते, $name';
  @override
  String get talk => 'बात करें';
  @override
  String get talkSubtitle => 'दवाइयों के बारे में पूछें या परिवार को कॉल करें';
  @override
  String get talkSemantics => 'बात करें। अपनी दवाइयों के बारे में पूछें या परिवार को कॉल करें।';
  @override
  String medicinesHeader(int count, {required bool dueNow}) => dueNow ? '$count दवाइयाँ अभी लेनी हैं' : '$count दवाइयाँ आने वाली हैं';
  @override
  String seeFullSchedule(int taken, int total) => 'आज का पूरा शेड्यूल देखें ($taken/$total ली गईं)';
  @override
  String get emergency => 'आपातकाल';
  @override
  String get playGame => 'खेल खेलें';
  @override
  String get weekActivity => 'इस हफ्ते की गतिविधि देखें';
  @override
  String get myCareTeam => 'मेरी देखभाल टीम';
  @override
  String get allCaughtUp => 'सब हो गया! अभी कोई दवा लेनी बाकी नहीं है।';
  @override
  String get takeNow => 'अभी लें';
  @override
  String get nextMedicine => 'अगली दवा';
  @override
  String tomorrowAt(String time) => 'कल, $time';
  @override
  String availableAt(String when) => '$when से उपलब्ध';
  @override
  String get takeMedicine => 'दवा ले ली';
  @override
  String get takeMedicineLate => 'दवा ले ली (देर से)';
  @override
  String get lateDoseHint => 'इस खुराक में देर हो गई है। इसे देर से ली गई दर्ज किया जाएगा।';

  @override
  String get emergencySosTitle => 'आपातकालीन SOS';
  @override
  String get sosConfirmMessage => 'इससे आपके देखभाल करने वालों को तुरंत सूचना मिलेगी और आप अपने आपातकालीन संपर्कों को कॉल कर सकेंगे। जारी रखें?';
  @override
  String get sosConfirmLabel => 'हाँ, मुझे मदद चाहिए';
  @override
  String get caregiversAlerted => 'आपके देखभाल करने वालों को सूचना भेज दी गई है।';
  @override
  String get couldNotSendTitle => 'अलर्ट नहीं भेजा जा सका';
  @override
  String get couldNotSendMessage =>
      'सर्वर से संपर्क नहीं हो सका, इसलिए आपके देखभाल करने वालों को सूचना नहीं मिली है। कृपया अभी अपने किसी आपातकालीन संपर्क को सीधे कॉल करें।';
  @override
  String get callAContact => 'किसी संपर्क को कॉल करें';
  @override
  String get imOkNowTitle => 'अब मैं ठीक हूँ';
  @override
  String get imOkMessage => 'इससे आपके देखभाल करने वालों को पता चलेगा कि आपातकाल खत्म हो गया है।';
  @override
  String get imOk => 'मैं ठीक हूँ';
  @override
  String get emergencyContacts => 'आपातकालीन संपर्क';
  @override
  String get sosIdlePrompt => 'अगर आपको अभी मदद चाहिए, तो नीचे का बटन दबाएँ।';
  @override
  String get sosIdleFooter => 'आपकी पुष्टि के बाद आपके देखभाल करने वालों को सूचना दी जाएगी।';
  @override
  String get caregiverResponding => 'एक देखभाल करने वाले ने इसे देख लिया है और मदद के लिए आ रहे हैं।';
  @override
  String get caregiversNotified => 'आपके देखभाल करने वालों को सूचित कर दिया गया है।';
  @override
  String get emergencyActive => 'आपातकाल चालू है';
  @override
  String get callForHelp => 'मदद के लिए कॉल करें';
  @override
  String get noEmergencyContacts => 'अभी तक कोई आपातकालीन संपर्क नहीं जोड़ा गया है।';

  @override
  String get voiceAssistant => 'आवाज़ सहायक';
  @override
  String get didntCatch => 'मैं समझ नहीं पाया। कृपया फिर से बोलें, या स्क्रीन का उपयोग करें।';
  @override
  String get tapMic => 'माइक्रोफ़ोन दबाएँ और बोलें';
  @override
  List<String> get voiceExamples => const [
    "बोलकर देखें: 'क्या मैंने दवा ली?'",
    "बोलकर देखें: 'आज मैं कितने कदम चला?'",
    "बोलकर देखें: 'कल रात कितनी नींद आई?'",
  ];
  @override
  String get youSaid => 'आपने कहा';
  @override
  String get voiceListening => 'सुन रहा हूँ…';
  @override
  String get voiceThinking => 'सोच रहा हूँ…';
  @override
  String get voiceSpeaking => 'बोल रहा हूँ…';
  @override
  String get voiceIdlePrompt => 'माइक्रोफ़ोन दबाएँ और बोलें';
  @override
  String get voiceFollowUp => 'आपके जवाब का इंतज़ार है';
  @override
  String get voiceStop => 'रोकें';
  @override
  String get voiceRepeat => 'फिर से सुनें';
  @override
  String get voiceYes => 'हाँ';
  @override
  String get voiceNo => 'नहीं';
  @override
  String get voiceTypeInstead => 'लिखकर पूछें';
  @override
  String get voiceTypeHint => 'जो कहना है, यहाँ लिखें';
  @override
  String get voiceSend => 'भेजें';
  @override
  String get voiceNewChat => 'नई बातचीत';
  @override
  String get voiceMicDenied => 'साथी माइक्रोफ़ोन का उपयोग नहीं कर पा रहा। कृपया फ़ोन की सेटिंग में माइक्रोफ़ोन की अनुमति दें, या लिखकर पूछें।';
  @override
  String get voiceUnavailable => 'इस डिवाइस पर आवाज़ पहचान उपलब्ध नहीं है। आप लिखकर पूछ सकते हैं।';
  @override
  String get voiceNetworkError => 'आवाज़ पहचान के लिए इंटरनेट चाहिए। कृपया कनेक्शन जाँचें और फिर कोशिश करें।';
  @override
  String get voiceTryThese => 'आप कह सकते हैं';
  @override
  String get voicePrivacyNote => 'माइक्रोफ़ोन तभी सुनता है जब आप उसे दबाते हैं। आपकी आवाज़ समझने के लिए सुरक्षित रूप से हमारे पार्टनर Sarvam AI को भेजी जा सकती है। साथी रिकॉर्डिंग नहीं रखता।';
  @override
  List<String> get voiceSuggestions => const [
    'क्या मैंने आज दवा ली?',
    'मेरी दवाइयाँ कौन सी हैं?',
    'आज मैं कितने कदम चला?',
    'मेरी बेटी को कॉल करो',
    'गेम खोलो',
    'दवा सुरक्षा दिखाओ',
    'मेरा बीपी बताओ',
    'केयरगिवर ढूँढो',
    'मैसेज दिखाओ',
    'आप क्या कर सकते हैं?',
  ];

  @override
  String get assistantSubtitle => 'आपका देखभाल सहायक';
  @override
  String get assistantOpen => 'SathiAI से पूछें';
  @override
  String get assistantNamaste => 'नमस्ते! 👋';
  @override
  String get assistantGreeting => 'आज मैं आपकी क्या मदद करूँ?';
  @override
  String get quickMedicine => 'दवा की जानकारी';
  @override
  String get quickHealth => 'सेहत की जाँच';
  @override
  String get quickBookings => 'मेरी बुकिंग';
  @override
  String get quickMore => 'और सेवाएँ';
  @override
  String get assistantTapWave => 'बोलने के लिए वेव दबाएँ';
  @override
  String get assistantTapWaveHint => 'दवा, सेहत, बुकिंग या देखभाल के बारे में पूछें।';
  @override
  String get assistantTypeMessage => 'अपना संदेश लिखें...';
  @override
  String get voiceTapToSend => 'बोलना पूरा होने पर फिर दबाएँ';
  @override
  String get assistantInfoTitle => 'SathiAI के बारे में';
  @override
  String get assistantInfoBody => 'हिंदी, अंग्रेज़ी या दोनों मिलाकर बोलें या लिखें। SathiAI आपकी दवाओं और सेहत के बारे में बता सकता है, बुकिंग पढ़ सकता है, स्क्रीन खोल सकता है, और आपके हाँ कहने पर परिवार को कॉल या मैसेज कर सकता है। जवाब AI से आते हैं और ग़लत हो सकते हैं। SathiAI डॉक्टर नहीं है। इमरजेंसी में SOS दबाएँ या 112 पर कॉल करें।';
  @override
  String get askMedicineInfo => 'मेरी दवा के बारे में बताओ';
  @override
  String get askHealthSummary => 'मेरी सेहत कैसी है?';
  @override
  String get askBookings => 'मेरी बुकिंग';
  @override
  String get askWhoMissed => 'आज किसकी दवा छूट गई?';
  @override
  String get askEldersSummary => 'सारांश बताओ';
  @override
  List<String> get voiceCaregiverSuggestions => const [
    'सारांश बताओ',
    'आज किसकी दवा छूट गई?',
    'मेरी माँ की सेहत दिखाओ',
    'केयरगिवर ढूँढो',
    'मैसेज दिखाओ',
    'आप क्या कर सकते हैं?',
  ];

  @override
  String get familyConnect => 'परिवार से बात करें';
  @override
  String get familyConnectSubtitle => 'परिवार को कॉल, वीडियो कॉल या मैसेज करें';
  @override
  String get voiceCall => 'कॉल';
  @override
  String get videoCall => 'वीडियो';
  @override
  String get chat => 'चैट';
  @override
  String get recentCalls => 'हाल की कॉल';
  @override
  String get noFamilyToContact => 'अभी कोई परिवार सदस्य नहीं है। परिवार लिंक स्वीकार होने के बाद आप यहाँ एक-दूसरे को कॉल और मैसेज कर सकते हैं।';
  @override
  String get noCallsYet => 'अभी कोई कॉल नहीं।';
  @override
  String get typeMessage => 'मैसेज लिखें';
  @override
  String get noMessagesYet => 'अभी कोई मैसेज नहीं। नमस्ते कहें!';
  @override
  String get incomingVoiceCall => 'कॉल आ रही है';
  @override
  String get incomingVideoCall => 'वीडियो कॉल आ रही है';
  @override
  String get accept => 'उठाएँ';
  @override
  String get decline => 'काटें';
  @override
  String get endCall => 'कॉल खत्म करें';
  @override
  String get mute => 'म्यूट';
  @override
  String get unmute => 'अनम्यूट';
  @override
  String get cameraOn => 'कैमरा चालू';
  @override
  String get cameraOff => 'कैमरा बंद';
  @override
  String get switchCamera => 'कैमरा बदलें';
  @override
  String get speaker => 'स्पीकर';
  @override
  String get calling => 'कॉल लग रही है…';
  @override
  String get connectingCall => 'जुड़ रहा है…';
  @override
  String get reconnecting => 'फिर से जुड़ रहा है…';
  @override
  String get online => 'ऑनलाइन';
  @override
  String get offline => 'ऑफ़लाइन';
  @override
  String get missedCall => 'मिस्ड कॉल';
  @override
  String callConfirm(String name, {required bool video}) => video ? '$name को वीडियो कॉल करें?' : '$name को कॉल करें?';

  @override
  String get messagesTitle => 'संदेश';
  @override
  String get searchMessagesHint => 'लोग और संदेश खोजें';
  @override
  String get filterAll => 'सभी';
  @override
  String get filterCaregivers => 'देखभाल करने वाले';
  @override
  String get filterElders => 'बुज़ुर्ग';
  @override
  String get filterSupport => 'सहायता';
  @override
  String get sathiAssistant => 'साथी सहायक';
  @override
  String get sathiAssistantSubtitle => 'कभी भी बोलकर मदद माँगें';
  @override
  String get supportNote => 'ऐप में अभी कोई लाइव सहायता टीम नहीं है। साथी सहायक दवाओं, रिमाइंडर और परिवार को कॉल करने में मदद कर सकता है।';
  @override
  String get people => 'लोग';
  @override
  String get noSearchResults => 'कुछ नहीं मिला';
  @override
  String get today => 'आज';
  @override
  String get yesterday => 'कल';
  @override
  String get typingNow => 'लिख रहे हैं…';
  @override
  String get loadOlderMessages => 'पुराने संदेश देखें';
  @override
  String get attach => 'जोड़ें';
  @override
  String get attachPhoto => 'फ़ोटो';
  @override
  String get attachCamera => 'फ़ोटो खींचें';
  @override
  String get attachVideo => 'वीडियो';
  @override
  String get attachFile => 'दस्तावेज़';
  @override
  String get shareCareUpdate => 'देखभाल की जानकारी भेजें';
  @override
  String get recordVoiceMessage => 'आवाज़ संदेश रिकॉर्ड करें';
  @override
  String get sendVoiceMessage => 'आवाज़ संदेश भेजें';
  @override
  String get cancelRecording => 'रिकॉर्डिंग रद्द करें';
  @override
  String get recordingNow => 'रिकॉर्ड हो रहा है…';
  @override
  String get micDeniedForVoice => 'आवाज़ संदेश के लिए माइक्रोफ़ोन की अनुमति दें।';
  @override
  String get kindPhoto => 'फ़ोटो';
  @override
  String get kindVideo => 'वीडियो';
  @override
  String get kindVoice => 'आवाज़ संदेश';
  @override
  String get kindFile => 'फ़ाइल';
  @override
  String get kindCard => 'देखभाल जानकारी';
  @override
  String fileTooLarge(int mb) => 'यह फ़ाइल बहुत बड़ी है। सीमा $mb MB है।';
  @override
  String get sendingNow => 'भेजा जा रहा है…';
  @override
  String get messageNotSent => 'संदेश नहीं भेजा जा सका। कृपया फिर कोशिश करें।';
  @override
  String get openAttachment => 'खोलें';
  @override
  String get play => 'चलाएँ';
  @override
  String get pause => 'रोकें';
  @override
  String get couldNotLoadFile => 'यह फ़ाइल नहीं खुल सकी।';
  @override
  String get cardMedicationReminder => 'दवा रिमाइंडर';
  @override
  String get cardSafetyAlert => 'दवा सुरक्षा चेतावनी';
  @override
  String get cardHealthUpdate => 'आज का स्वास्थ्य';
  @override
  String get cardNotFound => 'यह अब उपलब्ध नहीं है।';
  @override
  String get cardNotShared => 'स्वास्थ्य जानकारी साझा करना बंद है।';
  @override
  String get cardNoData => 'आज अभी कोई रीडिंग नहीं है।';
  @override
  String stepsCount(int n) => '$n कदम';
  @override
  String heartRateBpm(int bpm) => 'धड़कन $bpm bpm';
  @override
  String sleepDuration(int minutes) => 'नींद ${minutes ~/ 60} घं ${minutes % 60} मि';
  @override
  String get nothingToShare => 'अभी भेजने के लिए कुछ नहीं है।';
  @override
  String get healthSharingOffHint => 'वियरेबल्स में स्वास्थ्य जानकारी साझा करना चालू होने पर ही स्वास्थ्य अपडेट भेजे जा सकते हैं।';
  @override
  String newMessageFrom(String name) => '$name का नया संदेश';
  @override
  String get liveUpdatesPaused => 'फिर से जुड़ रहे हैं… नए संदेश देर से आ सकते हैं।';
  @override
  String severityLabel(String severity) => switch (severity) {
    'URGENT' => 'तुरंत ध्यान दें',
    'WARNING' => 'चेतावनी',
    _ => 'जानकारी के लिए',
  };
  @override
  String get captionHint => 'संदेश जोड़ें (वैकल्पिक)';
  @override
  String get demoDataLabel => 'डेमो डेटा';

  @override
  String get todaysSchedule => 'आज का शेड्यूल';
  @override
  String get noMedsToday => 'आज के लिए कोई दवा तय नहीं है।';
  @override
  String get noMedsTodayHint => 'शेड्यूल के साथ जोड़ी गई दवाइयाँ यहाँ हर दिन दिखेंगी।';
  @override
  String cachedScheduleNotice(String? savedAt) =>
      'ऑफ़लाइन होने से पहले सहेजा गया शेड्यूल दिखाया जा रहा है${savedAt == null ? '' : ' ($savedAt पर सहेजा गया)'}। ऑनलाइन होने पर नीचे खींचकर रीफ़्रेश करें।';
  @override
  String canMarkFrom(String time) => 'आप इसे $time से दर्ज कर सकते हैं।';
  @override
  String get lateTakingNow => 'देर हो गई। अभी लेने पर इसे देर से ली गई दर्ज किया जाएगा।';
  @override
  String get take => 'ले ली';
  @override
  String get skip => 'छोड़ें';
  @override
  String get statusTakenLate => 'देर से ली';
  @override
  String get statusTaken => 'ली गई';
  @override
  String get statusSkipped => 'छोड़ी गई';
  @override
  String get statusMissed => 'छूट गई';
  @override
  String get statusDue => 'लेनी है';
  @override
  String get statusUpcoming => 'आने वाली';
  @override
  String get myMedicines => 'मेरी दवाइयाँ';
  @override
  String get medicineSafety => 'दवा सुरक्षा';
  @override
  String get addMedicine => 'दवा जोड़ें';
  @override
  String get noMedicinesYet => 'अभी कोई दवा नहीं';
  @override
  String get noMedicinesHint => 'शुरू करने के लिए "दवा जोड़ें" दबाएँ।';
  @override
  String get safetyCheckTitle => 'दवा सुरक्षा जाँच';
  @override
  String get safetyCheckSubtitle => 'चिंताएँ, दुष्प्रभाव और स्वास्थ्य जानकारी';

  @override
  String get roleElder => 'बुज़ुर्ग';
  @override
  String get roleCaregiver => 'देखभालकर्ता';
  @override
  String get account => 'खाता';
  @override
  String get email => 'ईमेल';
  @override
  String get phone => 'फ़ोन';
  @override
  String get notAdded => 'नहीं जोड़ा गया';
  @override
  String get language => 'भाषा';
  @override
  String get preferences => 'पसंद';
  @override
  String get settings => 'सेटिंग्स';
  @override
  String get settingsSubtitle => 'अलर्ट, भाषा और लॉग आउट';
  @override
  String get editProfile => 'प्रोफ़ाइल बदलें';
  @override
  String get fullName => 'पूरा नाम';
  @override
  String get phoneOptional => 'फ़ोन नंबर (वैकल्पिक)';
  @override
  String get nameRequired => 'कृपया अपना नाम लिखें';
  @override
  String get invalidPhone => 'सही फ़ोन नंबर लिखें';
  @override
  String get invalidPhone10 => '10 अंकों का सही मोबाइल नंबर लिखें';
  @override
  String get profileSaved => 'प्रोफ़ाइल सहेज ली गई';
  @override
  String get emailCannotChange => 'ईमेल यहाँ नहीं बदला जा सकता।';
  @override
  String get chooseLanguage => 'भाषा चुनें';
  @override
  String get languageNote => 'इससे मुख्य स्क्रीन और आवाज़ सहायक की भाषा बदलती है। कुछ विस्तृत स्क्रीन अभी अंग्रेज़ी में हैं।';
  @override
  String get languageUpdated => 'भाषा बदल दी गई';
  @override
  String get logOut => 'लॉग आउट';
  @override
  String get logOutConfirmTitle => 'लॉग आउट करें?';
  @override
  String get logOutConfirmMessage => 'ऐप इस्तेमाल करने के लिए आपको फिर से लॉग इन करना होगा।';
  @override
  String get missedDoseAlerts => 'छूटी खुराक के अलर्ट';
  @override
  String get missedDoseAlertsSubtitle => 'जब किसी जुड़े बुज़ुर्ग की तय खुराक छूट जाए, तो सूचना पाएँ।';

  @override
  String get myProfile => 'मेरी प्रोफ़ाइल';
  @override
  String get myProfileSubtitle => 'आपका खाता, देखभाल और पसंद';
  @override
  String get elderAccount => 'बुज़ुर्ग खाता';
  @override
  String get caregiverAccount => 'देखभालकर्ता खाता';
  @override
  String memberSince(String date) => '$date से सदस्य';
  @override
  String get signedInSecurely => 'सुरक्षित रूप से लॉग इन';
  @override
  String get addPhoto => 'फ़ोटो जोड़ें';
  @override
  String get changePhoto => 'फ़ोटो बदलें';
  @override
  String get chooseFromGallery => 'गैलरी से चुनें';
  @override
  String get takePhoto => 'फ़ोटो खींचें';
  @override
  String get removePhoto => 'फ़ोटो हटाएँ';
  @override
  String get photoUpdated => 'फ़ोटो बदल दी गई';
  @override
  String get photoRemoved => 'फ़ोटो हटा दी गई';
  @override
  String get uploadingPhoto => 'आपकी फ़ोटो सहेजी जा रही है…';
  @override
  String profilePhotoOf(String name) => '$name की प्रोफ़ाइल फ़ोटो';
  @override
  String get couldNotOpenPhotos => 'आपकी फ़ोटो नहीं खुल सकीं। कृपया ऐप की अनुमति जाँचें और फिर कोशिश करें।';
  @override
  String get unsupportedPhoto => 'कृपया JPEG, PNG या WebP फ़ोटो चुनें।';
  @override
  String get profileRefreshFailed => 'प्रोफ़ाइल अपडेट नहीं हो सकी। आपकी सहेजी गई जानकारी दिखाई जा रही है।';
  @override
  String get tryAgain => 'फिर कोशिश करें';
  @override
  String get viewAll => 'सभी देखें';
  @override
  String get quickActions => 'जल्दी के काम';
  @override
  String get statActiveMedicines => 'चालू दवाइयाँ';
  @override
  String get statTakenToday => 'आज ली गईं';
  @override
  String get statTaken30Days => 'ली गईं (30 दिन)';
  @override
  String get statFamilyCaregivers => 'परिवार के देखभालकर्ता';
  @override
  String get statEldersLinked => 'जुड़े बुज़ुर्ग';
  @override
  String get statActiveAlerts => 'चालू अलर्ट';
  @override
  String get statUnreadNotices => 'बिना पढ़ी सूचनाएँ';
  @override
  String get statPendingInvites => 'बाकी निमंत्रण';
  @override
  String get statNoData => 'अभी कोई खुराक नहीं';
  @override
  String get statCouldNotLoad => 'लोड नहीं हुआ। फिर कोशिश के लिए टैप करें।';
  @override
  String get eldersInYourCare => 'आपकी देखभाल में बुज़ुर्ग';
  @override
  String get noEldersLinked => 'अभी कोई बुज़ुर्ग नहीं जुड़े हैं। उनकी देखभाल यहाँ देखने के लिए बुज़ुर्ग टैब से निमंत्रण भेजें।';
  @override
  String get openCareTeam => 'देखभाल टीम खोलें';
  @override
  String get linked => 'जुड़े हुए';
  @override
  String get actionTodaysMedicinesSubtitle => 'आज का आपका समय-सारणी';
  @override
  String get actionMessagesSubtitle => 'परिवार से चैट या कॉल करें';
  @override
  String get actionEmergencyContactsSubtitle => 'आपातकाल में किसे कॉल करें';
  @override
  String get healthData => 'स्वास्थ्य डेटा';
  @override
  String get healthDataSubtitle => 'कदम, धड़कन और भी बहुत कुछ';
  @override
  String get notifications => 'सूचनाएँ';
  @override
  String get notificationsSubtitle => 'छूटी खुराक और अपडेट';
  @override
  String get emergencyAlerts => 'आपातकालीन अलर्ट';
  @override
  String get emergencyAlertsSubtitle => 'आपके बुज़ुर्गों का SOS';
  @override
  String get eldersAndInvites => 'बुज़ुर्ग और निमंत्रण';
  @override
  String get eldersAndInvitesSubtitle => 'परिवार के जुड़ाव सँभालें';
  @override
  String get familyAndCaregivers => 'परिवार और देखभालकर्ता';
  @override
  String get familyAndCaregiversSubtitle => 'आपकी देखभाल कौन देख सकता है';
  @override
  String get healthProfile => 'स्वास्थ्य प्रोफ़ाइल';
  @override
  String get healthProfileSubtitle => 'एलर्जी, किडनी और लिवर की सेहत';
  @override
  String get needHelp => 'मदद चाहिए?';
  @override
  String get needHelpSubtitle => 'साथी और आपका परिवार आपके साथ हैं।';
  @override
  String get getHelp => 'मदद लें';
  @override
  String get talkToSathi => 'साथी से बात करें';
  @override
  String get talkToSathiSubtitle => 'आवाज़ सहायक से कुछ भी पूछें';
  @override
  String get messageFamily => 'परिवार को संदेश भेजें';
  @override
  String get emergencySosSubtitle => 'परिवार को तुरंत सूचित करें';

  @override
  String get careProviders => 'देखभाल टीम';
  @override
  String serviceLabel(String type) => switch (type) {
    'NURSING' => 'नर्सिंग देखभाल',
    'ELDER_CARE' => 'बुज़ुर्ग देखभाल',
    'PHYSIOTHERAPY' => 'फ़िज़ियोथेरेपी',
    'COMPANION' => 'साथी देखभाल',
    _ => 'अन्य',
  };
  @override
  String get all => 'सभी';
  @override
  String get noProvidersElder => 'अभी कोई देखभाल करने वाला नहीं जोड़ा गया है। आपका परिवार आपकी नर्स, फ़िज़ियो और सहायकों को यहाँ जोड़ सकता है।';
  @override
  String noProvidersCaregiver(String elderName) =>
      '$elderName के लिए अभी कोई देखभाल करने वाला नहीं जोड़ा गया है। उनकी नर्स, फ़िज़ियो और सहायकों को जोड़ें, ताकि परिवार उन्हें एक टैप में कॉल कर सके।';
  @override
  String get noProvidersOfType => 'इस प्रकार का कोई अभी नहीं जोड़ा गया है।';
  @override
  String visits(String schedule) => 'आने का समय: $schedule';
  @override
  String addedBy(String name) => '$name ने जोड़ा';
  @override
  String get familyManagesList => 'यह सूची आपका परिवार अपडेट रखता है।';
  @override
  String get careProvidersDisclaimer => 'SathiAI किसी की सिफ़ारिश, जाँच या बुकिंग नहीं करता। इस सूची में सिर्फ़ वही लोग हैं जिन्हें आपके परिवार ने जोड़ा है।';
  @override
  String get addProvider => 'देखभाल करने वाला जोड़ें';
  @override
  String get editProvider => 'जानकारी बदलें';
  @override
  String get serviceType => 'देखभाल का प्रकार';
  @override
  String get providerName => 'नाम';
  @override
  String get providerPhone => 'फ़ोन नंबर';
  @override
  String get whatsAppHint => 'WhatsApp के लिए देश का कोड (जैसे +91) भी लिखें।';
  @override
  String get organizationOptional => 'एजेंसी या क्लिनिक (वैकल्पिक)';
  @override
  String get visitTimesOptional => 'आने का समय (वैकल्पिक)';
  @override
  String get visitTimesHint => 'जैसे सोम, बुध, शुक्र सुबह 10 बजे';
  @override
  String get notesOptional => 'टिप्पणी (वैकल्पिक)';
  @override
  String get removeProviderTitle => 'सूची से हटाएँ?';
  @override
  String removeProviderMessage(String name) => '$name को इस सूची से हटाएँ?';
  @override
  String get providerSaved => 'सहेजा गया';
  @override
  String providerRemoved(String name) => '$name को हटा दिया गया';

  // --- Health Tracker ---
  @override
  String get healthTrackerTitle => 'स्वास्थ्य ट्रैकर';
  @override
  String get healthTrackerSubtitle => 'रीडिंग, रुझान और दवाएँ एक जगह';
  @override
  String get addRecord => 'रिकॉर्ड जोड़ें';
  @override
  String get viewProfile => 'प्रोफ़ाइल देखें';
  @override
  String ageYears(int n) => 'उम्र $n';
  @override
  String get vitalBloodPressure => 'रक्तचाप';
  @override
  String get vitalBloodSugar => 'ब्लड शुगर';
  @override
  String get vitalHeartRate => 'हृदय गति';
  @override
  String get vitalTemperature => 'तापमान';
  @override
  String get vitalBloodOxygen => 'ऑक्सीजन (SpO2)';
  @override
  String get noReadingYet => 'अभी कोई रीडिंग नहीं';
  @override
  String get sourceManual => 'हाथ से';
  @override
  String get sourceWatch => 'घड़ी';
  @override
  String get sourceDemo => 'डेमो';
  @override
  String get healthTrends => 'स्वास्थ्य रुझान';
  @override
  String get last7Days => 'पिछले 7 दिन';
  @override
  String get last30Days => 'पिछले 30 दिन';
  @override
  String get noTrendData => 'इस अवधि में अभी कोई रीडिंग नहीं।';
  @override
  String get trendTapHint => 'किसी दिन को देखने के लिए ग्राफ़ पर टैप करें। जिन दिनों रीडिंग नहीं है, वे खाली हैं।';
  @override
  String get systolicShort => 'सिस्टोलिक';
  @override
  String get diastolicShort => 'डायस्टोलिक';
  @override
  String get dailyAverage => 'दिन का औसत';
  @override
  String get medicationReminders => 'दवा रिमाइंडर';
  @override
  String get statusPending => 'बाकी';
  @override
  String get markAsTaken => 'ली गई चिह्नित करें';
  @override
  String get skipThisDose => 'यह खुराक छोड़ें';
  @override
  String get doseUpdated => 'दवा अपडेट हुई';
  @override
  String get recentHealthLogs => 'हाल के स्वास्थ्य लॉग';
  @override
  String get allHealthLogs => 'सभी स्वास्थ्य लॉग';
  @override
  String get noHealthLogs => 'अभी कोई रीडिंग दर्ज नहीं। लिखने के लिए रिकॉर्ड जोड़ें दबाएँ।';
  @override
  String get loadMore => 'और देखें';
  @override
  String get deleteReading => 'हटाएँ';
  @override
  String get deleteReadingTitle => 'यह रीडिंग हटाएँ?';
  @override
  String get deleteReadingMessage => 'यह परिवार के सभी लोगों के स्वास्थ्य रिकॉर्ड से हट जाएगी।';
  @override
  String get readingSaved => 'रीडिंग सहेजी गई';
  @override
  String get readingUpdated => 'रीडिंग बदली गई';
  @override
  String get readingDeleted => 'रीडिंग हटाई गई';
  @override
  String get addReadingTitle => 'रीडिंग जोड़ें';
  @override
  String get editReadingTitle => 'रीडिंग बदलें';
  @override
  String get readingType => 'आपने क्या मापा?';
  @override
  String valueIn(String unit) => 'मान ($unit)';
  @override
  String get topNumber => 'ऊपरी संख्या (सिस्टोलिक)';
  @override
  String get bottomNumber => 'निचली संख्या (डायस्टोलिक)';
  @override
  String get measuredAt => 'कब मापा गया?';
  @override
  String get enterANumber => 'कृपया एक संख्या लिखें।';
  @override
  String get savingReading => 'सहेजा जा रहा है…';
  @override
  String addedByName(String name) => '$name ने जोड़ा';
  @override
  String get fromDeviceReadOnly => 'डिवाइस से — यहाँ बदली नहीं जा सकती';
  @override
  String get valuesAsRecorded => 'मान वैसे ही दिखाए गए हैं जैसे दर्ज हुए। इनका मतलब डॉक्टर से पूछें।';
  @override
  String get smartwatch => 'स्मार्टवॉच';
  @override
  String get watchSteps => 'कदम';
  @override
  String get watchSleep => 'नींद';
  @override
  String get watchWalking => 'चलना';
  @override
  String get watchNotConnected => 'कोई स्मार्टवॉच नहीं जुड़ी। रीडिंग फिर भी हाथ से जोड़ी जा सकती हैं।';
  @override
  String get watchNotConnectedCaregiver => 'अभी कोई स्मार्टवॉच नहीं जुड़ी।';
  @override
  String get watchNoData => 'घड़ी ने अभी ये रीडिंग नहीं भेजीं।';
  @override
  String get connectWatch => 'घड़ी जोड़ें';
  @override
  String get manageWatch => 'घड़ी का विवरण';
  @override
  String get loadDemoWatch => 'डेमो घड़ी डेटा लोड करें';
  @override
  String get seeExample => 'उदाहरण देखें';
  @override
  String get exitExample => 'असली रीडिंग पर लौटें';
  @override
  String get exampleNote => 'यह पेज कैसा दिखेगा, यह दिखाने के लिए बनाया गया उदाहरण है। यह सहेजा नहीं जाता और किसी व्यक्ति का नहीं है।';
  @override
  String lastSyncedAt(String when) => 'आखिरी सिंक $when';
  @override
  String get notSharedTitle => 'स्वास्थ्य रीडिंग साझा नहीं की गई हैं';
  @override
  String notSharedMessage(String name) => '$name ने अभी परिवार के साथ स्वास्थ्य रीडिंग साझा नहीं की है। वे इसे वियरेबल्स में चालू कर सकते हैं।';
  @override
  String get couldNotLoadHealth => 'स्वास्थ्य रीडिंग लोड नहीं हो सकीं।';
  @override
  String get noLovedOneLinked => 'स्वास्थ्य रीडिंग देखने के लिए किसी अपने से जुड़ें।';
  @override
  String get chooseLovedOne => 'किसी अपने को चुनें';
  @override
  String get yourLovedOne => 'आपके अपने';
  @override
  String get moreOptions => 'और विकल्प';
  @override
  String get justNow => 'अभी';
  @override
  String get futureTimeNotAllowed => 'रीडिंग का समय भविष्य का नहीं हो सकता।';
  @override
  String get temperatureRangeF => 'कृपया मान जाँचें। यह 86 से 113 °F के बीच होना चाहिए।';
}

class _AppStringsDelegate extends LocalizationsDelegate<AppStrings> {
  const _AppStringsDelegate();

  @override
  bool isSupported(Locale locale) => appLanguages.any((l) => l.code == locale.languageCode);

  @override
  Future<AppStrings> load(Locale locale) => SynchronousFuture(AppStrings.forLanguage(locale.languageCode));

  @override
  bool shouldReload(_AppStringsDelegate old) => false;
}
