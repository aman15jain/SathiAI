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
  String get voicePrivacyNote => 'The microphone only listens after you tap it. No audio is recorded.';
  @override
  List<String> get voiceSuggestions => const [
    'Did I take my medicine today?',
    'What medicines do I take?',
    'How many steps did I walk today?',
    'Call my daughter',
    'Open games',
    'Show my medicine safety',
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
  String get voicePrivacyNote => 'माइक्रोफ़ोन तभी सुनता है जब आप उसे दबाते हैं। कोई आवाज़ रिकॉर्ड नहीं होती।';
  @override
  List<String> get voiceSuggestions => const [
    'क्या मैंने आज दवा ली?',
    'मेरी दवाइयाँ कौन सी हैं?',
    'आज मैं कितने कदम चला?',
    'मेरी बेटी को कॉल करो',
    'गेम खोलो',
    'दवा सुरक्षा दिखाओ',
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
