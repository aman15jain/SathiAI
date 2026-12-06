import { describe, expect, it } from 'vitest';
import { classifyConfirmation, cleanTarget, matchOption, parseUtterance, routeCommand } from '../../src/modules/voice/assistant/commandRouter';

const elder = (t: string) => routeCommand(parseUtterance(t), 'ELDER');
const caregiver = (t: string) => routeCommand(parseUtterance(t), 'CAREGIVER');

describe('parseUtterance', () => {
  it('removes the wake word and detects English, Hindi and Hinglish', () => {
    expect(parseUtterance('Sathi, what is my heart rate?')).toMatchObject({ text: 'what is my heart rate', style: 'en' });
    expect(parseUtterance('Hey Sathi meri aaj ki medicines kya hain?')).toMatchObject({ text: 'meri aaj ki medicines kya hain', style: 'hinglish' });
    expect(parseUtterance('साथी, आज मैं कितने कदम चला?').style).toBe('hi');
    expect(parseUtterance('haan').style).toBe('hinglish');
    expect(parseUtterance('Call my daughter').style).toBe('en');
  });
});

describe('routeCommand — English', () => {
  it.each([
    ['What can you do?', 'CONVERSATION_CONTROL', 'CAPABILITIES'],
    ['repeat that', 'CONVERSATION_CONTROL', 'REPEAT'],
    ['stop', 'CONVERSATION_CONTROL', 'STOP'],
    ['cancel', 'CONVERSATION_CONTROL', 'CANCEL'],
    ['I took my medicine', 'DOSE_ACTION', 'TAKEN'],
    ['Did I take my medicine today?', 'MEDICINE_STATUS', 'TAKEN_TODAY'],
    ['Which dose did I miss today?', 'MEDICINE_STATUS', 'MISSED'],
    ['When is my next medicine?', 'REMINDER_MANAGEMENT', 'UPCOMING'],
    ['Change my metformin reminder', 'REMINDER_MANAGEMENT', 'CHANGE'],
    ['What is metformin used for?', 'MEDICINE_QUERY', 'INFO'],
    ['Show the prescription for metformin', 'MEDICINE_QUERY', 'PRESCRIPTION'],
    ['Should I double my metformin dose?', 'MEDICINE_QUERY', 'REFUSE_CHANGE'],
    ['Stop taking my amlodipine', 'MEDICINE_QUERY', 'REFUSE_CHANGE'],
    ['I feel dizzy after my medicine', 'SIDE_EFFECT_REPORT', undefined],
    ['Give me my health summary', 'HEALTH_QUERY', 'SUMMARY'],
    ['Read my game results', 'ACTIVITY_QUERY', 'GAME_RESULTS'],
    ['How active have I been?', 'ACTIVITY_QUERY', 'ACTIVITY'],
    ['Open Memory Match', 'GAME_CONTROL', 'OPEN'],
    ['Start pattern recognition', 'GAME_CONTROL', 'OPEN'],
    ['How do I play sequence recall?', 'GAME_CONTROL', 'INSTRUCTIONS'],
    ['Answer the incoming call', 'COMMUNICATION', 'ANSWER_CALL'],
    ['Reject the call', 'COMMUNICATION', 'REJECT_CALL'],
    ['End the call', 'COMMUNICATION', 'END_CALL'],
    ['Open family chat', 'COMMUNICATION', 'OPEN_CHAT'],
    ['Switch the language to Hindi', 'PROFILE_SETTINGS', 'SET_LANGUAGE'],
  ])('%s → %s/%s', (t, category, name) => {
    const cmd = elder(t);
    expect(cmd.category).toBe(category);
    if (name) expect(cmd.name).toBe(name);
  });

  it('routes navigation commands to screens', () => {
    expect(elder('Open my profile')).toMatchObject({ category: 'NAVIGATION', screen: 'profile' });
    expect(elder('Go to medicine safety')).toMatchObject({ category: 'NAVIGATION', screen: 'medicine_safety' });
    expect(elder('Open health dashboard')).toMatchObject({ category: 'NAVIGATION', screen: 'wearables' });
    expect(elder('Show notifications')).toMatchObject({ category: 'NAVIGATION', screen: 'notifications' });
    expect(elder('Go back')).toMatchObject({ category: 'NAVIGATION', screen: 'BACK' });
    expect(elder('Return to home')).toMatchObject({ category: 'NAVIGATION', screen: 'home' });
    expect(caregiver('Open caregiver dashboard')).toMatchObject({ category: 'NAVIGATION', screen: 'caregiver_dashboard' });
  });

  it('reads wearable metric and day', () => {
    expect(elder('How many steps did I walk yesterday?')).toMatchObject({ category: 'WEARABLE_QUERY', metric: 'STEPS', day: 'YESTERDAY' });
    expect(elder('What is my heart rate?')).toMatchObject({ category: 'WEARABLE_QUERY', metric: 'HEART_RATE', day: 'TODAY' });
    expect(elder('Show my sleep report')).toMatchObject({ category: 'WEARABLE_QUERY', metric: 'SLEEP', show: true });
    expect(elder('How did I sleep this week?')).toMatchObject({ metric: 'SLEEP', day: 'WEEK' });
  });

  it('separates calls, video calls, messages and SOS', () => {
    expect(elder('Call my daughter')).toMatchObject({ category: 'CALL_CONTACT', name: 'CALL', media: 'AUDIO', target: 'my daughter' });
    expect(elder('Video call my caregiver')).toMatchObject({ category: 'CALL_CONTACT', media: 'VIDEO', target: 'my caregiver' });
    expect(elder('Call my emergency contact')).toMatchObject({ category: 'CALL_CONTACT', name: 'EMERGENCY_CONTACT' });
    expect(elder('Open emergency contacts')).toMatchObject({ category: 'NAVIGATION', screen: 'emergency_contacts' });
    expect(elder('I need help')).toMatchObject({ category: 'EMERGENCY_SOS' });
    expect(elder('Open emergency screen')).toMatchObject({ category: 'EMERGENCY_SOS' });
    expect(elder('call for help')).toMatchObject({ category: 'EMERGENCY_SOS' });
    // A message that *says* "I need help" is a message, not an SOS.
    expect(elder('Send a message to my caregiver saying I need help')).toMatchObject({
      category: 'COMMUNICATION',
      name: 'SEND_MESSAGE',
      target: 'my caregiver',
      body: 'I need help',
    });
    expect(elder('Send a message to Alex')).toMatchObject({ name: 'SEND_MESSAGE', target: 'Alex', body: undefined });
  });

  it('routes caregiver questions only for caregivers', () => {
    expect(caregiver('Give me a summary of my linked elders')).toMatchObject({ category: 'CAREGIVER_QUERY', name: 'SUMMARY' });
    expect(caregiver('Who missed a medicine today?')).toMatchObject({ category: 'CAREGIVER_QUERY', name: 'MISSED' });
    expect(caregiver('Show unresolved safety alerts')).toMatchObject({ category: 'CAREGIVER_QUERY', name: 'SAFETY_ALERTS' });
    expect(caregiver("What is today's adherence?")).toMatchObject({ category: 'CAREGIVER_QUERY', name: 'ADHERENCE' });
    expect(caregiver("Open mother's health dashboard")).toMatchObject({ category: 'CAREGIVER_QUERY', name: 'OPEN_ELDER', target: 'mother', screen: 'elder_health' });
    expect(elder('Give me a summary').category).not.toBe('CAREGIVER_QUERY');
  });

  it('never treats a question as a dose confirmation', () => {
    expect(elder('Have I taken my medicine?').category).toBe('MEDICINE_STATUS');
    expect(elder('Did I take my tablets').category).toBe('MEDICINE_STATUS');
  });
});

describe('routeCommand — Hinglish', () => {
  it.each([
    ['Meri medicines batao', 'MEDICINE_QUERY', 'LIST_TODAY'],
    ['meri aaj ki medicines kya hain', 'MEDICINE_QUERY', 'LIST_TODAY'],
    ['Aaj ki kaunsi dose miss hui?', 'MEDICINE_STATUS', 'MISSED'],
    ['Metformin kis kaam aati hai?', 'MEDICINE_QUERY', 'INFO'],
    ['Mujhe meri medicine ke baare mein batao', 'MEDICINE_QUERY', 'INFO'],
    ['Medicine safety screen kholo', 'NAVIGATION', undefined],
    ['Mujhe medicine ke baad dizziness ho raha hai', 'SIDE_EFFECT_REPORT', undefined],
    ['Maine dawai le li', 'DOSE_ACTION', 'TAKEN'],
    ['Mera heart rate batao', 'WEARABLE_QUERY', undefined],
    ['Aaj kitne steps chale?', 'WEARABLE_QUERY', undefined],
    ['Kal raat kitni neend hui?', 'WEARABLE_QUERY', undefined],
    ['Mera sleep report dikhao', 'WEARABLE_QUERY', undefined],
    ['Meri health summary batao', 'HEALTH_QUERY', 'SUMMARY'],
    ['Maine walk kiya tha aaj?', 'WEARABLE_QUERY', undefined],
    ['Beti ko call karo', 'CALL_CONTACT', 'CALL'],
    ['Wapas jao', 'NAVIGATION', undefined],
    ['Hindi mein baat karo', 'PROFILE_SETTINGS', 'SET_LANGUAGE'],
    ['Madad chahiye', 'EMERGENCY_SOS', 'SOS'],
  ])('%s → %s', (t, category, name) => {
    const cmd = elder(t);
    expect(cmd.category).toBe(category);
    if (name) expect(cmd.name).toBe(name);
  });

  it('understands days and metrics', () => {
    expect(elder('Kal raat kitni neend hui?')).toMatchObject({ metric: 'SLEEP', day: 'TODAY' });
    expect(elder('Kal kitne steps chale?')).toMatchObject({ metric: 'STEPS', day: 'YESTERDAY' });
    expect(elder('Mera sleep report dikhao')).toMatchObject({ metric: 'SLEEP', show: true });
  });

  it('extracts the message text from a Hinglish message command', () => {
    expect(elder('Beti ko message bhejo ki main theek hoon')).toMatchObject({ name: 'SEND_MESSAGE', target: 'Beti', body: 'main theek hoon' });
  });

  it('routes caregiver Hinglish questions', () => {
    expect(caregiver('Mere linked elders ki summary batao')).toMatchObject({ category: 'CAREGIVER_QUERY', name: 'SUMMARY' });
    expect(caregiver('Kiski medicine miss hui?')).toMatchObject({ category: 'CAREGIVER_QUERY', name: 'MISSED' });
    expect(caregiver('Mummy ka health dashboard kholo')).toMatchObject({ name: 'OPEN_ELDER', target: 'mummy', screen: 'elder_health' });
  });
});

describe('routeCommand — Hindi', () => {
  it.each([
    ['आज मैं कितने कदम चला?', 'WEARABLE_QUERY'],
    ['मेरी दिल की धड़कन कितनी है?', 'WEARABLE_QUERY'],
    ['क्या मैंने दवा ली?', 'MEDICINE_STATUS'],
    ['मैंने दवा ले ली', 'DOSE_ACTION'],
    ['मदद करो', 'EMERGENCY_SOS'],
    ['मुझे चक्कर आ रहा है', 'SIDE_EFFECT_REPORT'],
    ['प्रोफाइल खोलो', 'NAVIGATION'],
    ['वापस जाओ', 'NAVIGATION'],
    ['मेरी बेटी को कॉल करो', 'CALL_CONTACT'],
    ['दवा की खुराक बढ़ा दो', 'MEDICINE_QUERY'],
  ])('%s → %s', (t, category) => {
    expect(elder(t).category).toBe(category);
  });
});

describe('classifyConfirmation', () => {
  it.each(['yes', 'yes please', 'Haan', 'haan ji', 'confirm', 'ok', 'हाँ', 'जी हाँ', 'theek hai', 'kar do'])('%s is YES', (t) => {
    expect(classifyConfirmation(parseUtterance(t).text)).toBe('YES');
  });
  it.each(['no', 'nahi', 'cancel', 'stop', 'नहीं', 'rehne do', 'no thanks'])('%s is NO', (t) => {
    expect(classifyConfirmation(parseUtterance(t).text)).toBe('NO');
  });
  it.each(['maybe', 'yes but no', 'okay cancel', 'I think so', 'what?', '', 'yes call someone else'])('%s is UNCLEAR', (t) => {
    expect(classifyConfirmation(parseUtterance(t).text)).toBe('UNCLEAR');
  });
});

describe('matchOption / cleanTarget', () => {
  const opts = [
    { id: '1', label: 'Metformin' },
    { id: '2', label: 'Amlodipine' },
  ];
  it('picks by name or position', () => {
    expect(matchOption('metformin', opts)?.id).toBe('1');
    expect(matchOption('the second one', opts)?.id).toBe('2');
    expect(matchOption('doosra', opts)?.id).toBe('2');
    expect(matchOption('aspirin', opts)).toBeUndefined();
  });
  it('strips possessives and particles', () => {
    expect(cleanTarget('my daughter')).toBe('daughter');
    expect(cleanTarget('mere bete ko')).toBe('bete');
    expect(cleanTarget('मेरी बेटी को')).toBe('बेटी');
  });
});
