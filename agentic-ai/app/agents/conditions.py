"""Common health problems an elderly person may ask about ("I have asthma", "BP ki dawai batao").

Everything here is deterministic. The medicines a person hears about are never chosen by a model:
each condition has a short fixed list of candidates, and a candidate is only mentioned when the
knowledge base documents that use ("uses" section). Conditions where naming medicines does more harm
than good for older people (sleep, low mood, memory, infections) have no candidates on purpose.
The list must be reviewed by a clinician before production use."""
from __future__ import annotations

import re
from dataclasses import dataclass

from app.rag.knowledge import KnowledgeEntry, MedicineCatalog


@dataclass(frozen=True)
class Condition:
    id: str
    #: English name, given to the model so a Hindi or colloquial question is understood.
    name: str
    pattern: re.Pattern[str]
    #: What the "uses" text must mention for a candidate to count.
    use: re.Pattern[str] | None = None
    medicines: tuple[str, ...] = ()
    #: Key into URGENT: signs that mean help is needed now.
    urgent: str | None = None
    #: The fixed URGENT text is the whole answer: first aid is never left to a model.
    fixed: bool = False


def _c(id: str, name: str, pattern: str, use: str = "", medicines: str = "", urgent: str | None = None, fixed: bool = False) -> Condition:
    return Condition(id, name, re.compile(pattern, re.I), re.compile(use, re.I) if use else None, tuple(medicines.split()), urgent, fixed)


#: More specific conditions first: the first match is the one answered.
CONDITIONS: tuple[Condition, ...] = (
    _c("fracture", "a possible broken bone", r"\b(fractur\w*|broken (bone|leg|arm|hip|hand|wrist)|haddi\w* (toot|tut)\w*)\b|फ्रैक्चर|हड्डी टूट", urgent="fracture", fixed=True),
    _c("low_sugar", "low blood sugar", r"\b(low (blood )?sugar|sugar (is |level |bahut |very |gets |ho |went |has |gone )*(low|kam|down)|hypoglyc\w*)\b|शुगर.{0,12}(लो|कम|low)(?!\w)|लो शुगर", urgent="low_sugar", fixed=True),
    _c("vaccine", "vaccines", r"\b(vaccin\w*|flu shot|teeka|tika lag\w*)\b|टीका|वैक्सीन", urgent="vaccine", fixed=True),
    _c("asthma", "asthma", r"\b(asthma\w*|astma|wheez\w*|dama)\b|अस्थमा|दमा", r"asthma", "salbutamol budesonide montelukast", "asthma"),
    _c("copd", "COPD (long-term lung disease)", r"\b(copd|chronic bronchitis|emphysema)\b|सीओपीडी", r"obstructive|bronchitis", "ipratropium", "breathing"),
    _c("low_bp", "low blood pressure", r"\b(low (bp|blood pressure)|(bp|blood pressure) (is |hai |bahut |very |gets |ho |rehta )*(low|kam))\b|(बीपी|ब्लड प्रेशर|BP).{0,12}(लो|कम|low)\b|लो बीपी", urgent="faint"),
    _c("hypertension", "high blood pressure", r"\b(bp|blood pressure|hypertension|b\.p)\b|बीपी|ब्लड प्रेशर|रक्तचाप", r"hypertension|blood pressure", "amlodipine telmisartan losartan", "heart_stroke"),
    _c("diabetes", "diabetes (high blood sugar)", r"\b(diabet\w*|sugar (ki|ka|ke|patient|problem|disease|level|high|badh\w*|ho|hai)|(high|blood) sugar|madhumeh|shugar)\b|डायबिटीज|मधुमेह|शुगर|ब्लड शुगर", r"diabetes", "metformin glimepiride sitagliptin", "sugar"),
    _c("cholesterol", "high cholesterol", r"\b(cholest\w*|colestrol|triglycerides?)\b|कोलेस्ट्रॉल|कोलेस्ट्रोल", r"cholesterol|lipid", "atorvastatin rosuvastatin"),
    _c("thyroid", "thyroid problems", r"\b(thyroid|thairoid|hypothyroid\w*)\b|थायराइड|थायरॉइड|थाइरॉइड", r"hypothyroid", "levothyroxine"),
    _c("gout", "gout (high uric acid)", r"\b(gout|uric acid)\b|यूरिक एसिड|गाउट", r"gout", "allopurinol"),
    _c("osteoporosis", "weak bones (osteoporosis)", r"\b(osteoporosis|weak bones|haddiy\w* (kamzor|kamjor))\b|ऑस्टियोपोरोसिस|हड्डियाँ कमज़ोर|हड्डियां कमजोर", r"osteoporosis", "alendronate"),
    _c(
        "joint_pain",
        "joint, back or muscle pain",
        r"\b(arthritis|gathiya|(joint|knee|back|neck|shoulder|leg|hip|body|muscle)s? ?(pain\w*|ache\w*|hurts?|is paining|are paining)|ghutn\w*|jodo\w*|kamar\b|badan dard|pair\w* (mein|me) dard|haath\w* (mein|me) dard)"
        r"|घुटन|जोड़ों|कमर|गठिया|बदन दर्द|पैरों में दर्द|पैर में दर्द",
        r"pain|ache",
        "paracetamol",
    ),
    _c("fever", "fever", r"\b(fever|bukhaa?r|temperature (is )?high)\b|बुखार|बुख़ार", r"fever|pyrexia", "paracetamol", "fever"),
    _c("headache", "headache", r"\b(head ?aches?|head (is )?(paining|hurts|hurting)|migraine|sa?i?r ?(mein |me )?dard)\b|सिर ?(में )?दर्द|माइग्रेन", r"headache", "paracetamol", "heart_stroke"),
    _c("uti", "burning or trouble passing urine", r"\b(urin\w*|uti|peshaa?b|prostate)\b|पेशाब|प्रोस्टेट", urgent="fever"),
    _c("skin", "itching or skin allergy", r"\b(itch\w*|khujli|skin (allergy|problem|rash)|rash(es)?|allerg\w*)\b|खुजली|एलर्जी|दाने", r"itch|urticaria|prurit|allerg", "cetirizine calamine", "allergy"),
    _c("cold_cough", "cold and cough", r"\b(cough\w*|common cold|(have|got|caught) (a )?cold|cold and|khaa?nsi|zukaa?m|jukaa?m|sardi|sore throat|gala (kharab|dard)|runny nose)\b|खांसी|खाँसी|जुकाम|ज़ुकाम|सर्दी|गला", r"rhinitis|cough", "cetirizine dextromethorphan", "breathing"),
    _c("acidity", "acidity or gas", r"\b(acidity|acid reflux|heart ?burn|gas (problem|ban\w*|ho)|gastric|gastritis|indigestion|badhazmi|bloat\w*|khatti dakaa?r)\b|एसिडिटी|गैस|बदहज़मी|बदहजमी|सीने में जलन", r"heartburn|reflux|ulcer|acid", "famotidine omeprazole pantoprazole", "stomach"),
    _c("constipation", "constipation", r"\b(constipat\w*|kabz|kabj|qabz)\b|कब्ज|क़ब्ज़", r"constipation", "ispaghula lactulose", "stomach"),
    _c("diarrhoea", "loose motions", r"\b(diarr\w*|loose motions?|dast)\b|दस्त|लूज़ मोशन|लूज मोशन", r"dehydration|diarrh", "oral-rehydration-salts", "stomach"),
    _c("stomach", "stomach pain, nausea or vomiting", r"\b(stomach|tummy|pet (mein |me )?dard|nause\w*|vomit\w*|ulti)\b|पेट (में )?दर्द|उल्टी|मतली", urgent="stomach"),
    _c("anaemia", "low blood (anaemia)", r"\b(ana?emia|low h(a)?emoglobin|khoon ki kami)\b|खून की कमी|एनीमिया", r"an[a]?emia", "folic-acid"),
    _c("heart", "heart disease", r"\b(heart (disease|patient|problem|failure|bypass)|angina|dil ki bimari)\b|दिल की बीमारी|हार्ट", urgent="heart_stroke"),
    _c("swelling", "swollen feet or legs", r"\b(swollen|swelling|soojan|sujan)\b|सूजन", urgent="breathing"),
    _c("dizziness", "dizziness or weakness", r"\b(dizz\w*|giddi\w*|chakkar|weakness|kamzori|kamjori)\b|चक्कर|कमज़ोरी|कमजोरी", urgent="heart_stroke"),
    _c("glaucoma", "glaucoma", r"\b(glaucoma|kala motia)\b|ग्लूकोमा|काला मोतिया", r"glaucoma|intraocular", "timolol latanoprost"),
    _c("eyes", "eye problems", r"\b(cataract|motiyabind|blurr\w* vision|aankh\w*|eyes?)\b|मोतियाबिंद|आँख|आंख"),
    _c("kidney_liver", "kidney or liver disease", r"\b(kidney|liver) (disease|problem|patient|failure|stone\w*)|\bpathri\b|पथरी|किडनी|लिवर"),
    _c(
        "sleep",
        "trouble sleeping",
        r"\b(insomnia|sleepless\w*|(can'?t|cannot|can not|unable to|not able to|don'?t|trouble|difficulty|problem) (in )?(get )?sleep\w*|neend (nahi|nahin|na|ki)|nind (nahi|nahin|na))\b|नींद (नहीं|की|न )|अनिद्रा",
    ),
    _c("memory", "memory problems", r"\b(forget\w*|memory (loss|problem|weak)|dementia|alzheimer\w*|bhool(ne)? (jata|jati|ki)|yaad nahi)\b|भूल (जाता|जाती|जाते)|भूलने|याददाश्त|याद नहीं"),
    _c("parkinsons", "Parkinson's disease or shaking hands", r"\b(parkinson\w*|tremors?|(hands?|haath) (shak\w*|kaa?mp\w*))\b|पार्किंसन|हाथ काँप|हाथ कांप"),
    _c("mood", "low mood or worry", r"\b(depress\w*|anxi\w*|tension|ghabraa?hat)\b|डिप्रेशन|घबराहट|टेंशन|चिंता"),
)

#: Fixed text, added after the model's words.
URGENT: dict[str, dict[str, str]] = {
    "fracture": {
        "en": "A bone may be broken, so it needs a doctor and an X-ray today. Keep that part still, don't put weight on it, and don't try to straighten it or massage it. A cold cloth can ease the swelling. If you can't get up, hit your head, are bleeding or the pain is very bad, press SOS or call 112.",
        "hi": "हड्डी टूटी हो सकती है, इसलिए आज ही डॉक्टर को दिखाना और एक्स-रे कराना ज़रूरी है। उस हिस्से को हिलाएँ नहीं, उस पर वज़न न डालें, और उसे सीधा करने या मालिश करने की कोशिश न करें। ठंडे कपड़े से सूजन में आराम मिल सकता है। अगर उठ नहीं पा रहे, सिर में चोट लगी है, खून बह रहा है या दर्द बहुत तेज़ है, तो SOS दबाएँ या 112 पर कॉल करें।",
        "hinglish": "Haddi tooti ho sakti hai, isliye aaj hi doctor ko dikhana aur X-ray karana zaroori hai. Us hisse ko hilaayein nahi, us par wazan na daalein, aur use seedha karne ya maalish karne ki koshish na karein. Thande kapde se soojan mein aaram mil sakta hai. Agar uth nahi pa rahe, sir mein chot lagi hai, khoon beh raha hai ya dard bahut tez hai, toh SOS dabaayein ya 112 par call karein.",
    },
    "low_sugar": {
        "en": "If your sugar is low, sit down and have something sweet right now, like fruit juice, sugar or glucose, and tell someone near you. Check your sugar again after 15 minutes, and have it again if it is still low. Then eat a small snack and tell your doctor today. If the person is very drowsy, confused or can't swallow, don't put anything in their mouth: press SOS or call 112.",
        "hi": "अगर शुगर कम है, तो बैठ जाएँ और अभी कुछ मीठा लें, जैसे फलों का रस, चीनी या ग्लूकोज़, और पास में किसी को बताएँ। 15 मिनट बाद शुगर फिर जाँचें, और अब भी कम हो तो फिर मीठा लें। उसके बाद कुछ हल्का खाएँ और आज ही डॉक्टर को बताएँ। अगर व्यक्ति बहुत सुस्त या उलझन में हो या निगल न पाए, तो मुँह में कुछ न डालें: SOS दबाएँ या 112 पर कॉल करें।",
        "hinglish": "Agar sugar kam hai, toh baith jaayein aur abhi kuch meetha lein, jaise fruit juice, cheeni ya glucose, aur paas mein kisi ko bataayein. 15 minute baad sugar phir check karein, aur ab bhi kam ho toh phir meetha lein. Uske baad kuch halka khaayein aur aaj hi doctor ko bataayein. Agar vyakti bahut sust ya uljhan mein ho ya nigal na paaye, toh muh mein kuch na daalein: SOS dabaayein ya 112 par call karein.",
    },
    "vaccine": {
        "en": "Doctors often advise older people to take vaccines such as the yearly flu vaccine and the pneumonia vaccine. Which ones you need depends on your health and what you have already had, so ask your doctor at your next visit. Tell them about any allergy, or if you have a fever that day.",
        "hi": "डॉक्टर अक्सर बुज़ुर्गों को हर साल फ्लू का टीका और निमोनिया का टीका लगवाने की सलाह देते हैं। आपको कौन सा टीका चाहिए, यह आपकी सेहत और पहले लगे टीकों पर निर्भर है, इसलिए अगली बार डॉक्टर से पूछिए। कोई एलर्जी हो या उस दिन बुखार हो, तो उन्हें बताइए।",
        "hinglish": "Doctor aksar bade-buzurgon ko har saal flu ka teeka aur pneumonia ka teeka lagwane ki salah dete hain. Aapko kaun sa teeka chahiye, yeh aapki sehat aur pehle lage teekon par nirbhar hai, isliye agli baar doctor se poochhiye. Koi allergy ho ya us din bukhar ho, toh unhe bataiye.",
    },
    "asthma": {
        "en": "If your doctor has given you an inhaler, use it the way you were told. If you are struggling to breathe or to speak right now, press SOS or call 112.",
        "hi": "अगर डॉक्टर ने आपको इन्हेलर दिया है, तो बताए अनुसार उसे लें। अगर अभी साँस लेने या बोलने में बहुत तकलीफ़ है, तो SOS दबाएँ या 112 पर कॉल करें।",
        "hinglish": "Agar doctor ne aapko inhaler diya hai, toh bataye anusaar use lein. Agar abhi saans lene ya bolne mein bahut takleef hai, toh SOS dabaayein ya 112 par call karein.",
    },
    "breathing": {
        "en": "If you are struggling to breathe or to speak right now, press SOS or call 112.",
        "hi": "अगर अभी साँस लेने या बोलने में बहुत तकलीफ़ है, तो SOS दबाएँ या 112 पर कॉल करें।",
        "hinglish": "Agar abhi saans lene ya bolne mein bahut takleef hai, toh SOS dabaayein ya 112 par call karein.",
    },
    "heart_stroke": {
        "en": "If there is chest pain, a sudden very bad headache, or weakness on one side, press SOS or call 112.",
        "hi": "अगर सीने में दर्द, अचानक बहुत तेज़ सिरदर्द या शरीर के एक तरफ़ कमज़ोरी हो, तो SOS दबाएँ या 112 पर कॉल करें।",
        "hinglish": "Agar seene mein dard, achanak bahut tez sirdard ya sharir ke ek taraf kamzori ho, toh SOS dabaayein ya 112 par call karein.",
    },
    "sugar": {
        "en": "If you feel shaky, sweaty or confused, your sugar may be low: have something sweet now and tell your family.",
        "hi": "अगर काँपना, पसीना या घबराहट हो, तो शुगर कम हो सकती है: तुरंत कुछ मीठा लें और परिवार को बताएँ।",
        "hinglish": "Agar kaanpna, paseena ya ghabrahat ho, toh sugar kam ho sakti hai: turant kuch meetha lein aur family ko bataayein.",
    },
    "faint": {
        "en": "Sit or lie down if you feel faint. If you have fainted or have chest pain, press SOS or call 112.",
        "hi": "चक्कर आए तो बैठ या लेट जाएँ। बेहोशी या सीने में दर्द हो तो SOS दबाएँ या 112 पर कॉल करें।",
        "hinglish": "Chakkar aaye toh baith ya let jaayein. Behoshi ya seene mein dard ho toh SOS dabaayein ya 112 par call karein.",
    },
    "fever": {
        "en": "See a doctor the same day if there is high fever, shivering or confusion, or if it lasts more than two days.",
        "hi": "तेज़ बुखार, कंपकंपी या उलझन हो, या दो दिन से ज़्यादा रहे, तो उसी दिन डॉक्टर को दिखाएँ।",
        "hinglish": "Tez bukhar, kampkampi ya uljhan ho, ya do din se zyada rahe, toh usi din doctor ko dikhaayein.",
    },
    "stomach": {
        "en": "See a doctor quickly if the pain is severe, there is blood, or you can't keep water down.",
        "hi": "तेज़ दर्द हो, खून आए या पानी भी न रुके, तो जल्दी डॉक्टर को दिखाएँ।",
        "hinglish": "Tez dard ho, khoon aaye ya paani bhi na ruke, toh jaldi doctor ko dikhaayein.",
    },
    "allergy": {
        "en": "If your face, lips or tongue swell or breathing is hard, press SOS or call 112.",
        "hi": "अगर चेहरा, होंठ या जीभ सूज जाए या साँस में तकलीफ़ हो, तो SOS दबाएँ या 112 पर कॉल करें।",
        "hinglish": "Agar chehra, honth ya jeebh sooj jaaye ya saans mein takleef ho, toh SOS dabaayein ya 112 par call karein.",
    },
}


def find_condition(question: str) -> Condition | None:
    return next((c for c in CONDITIONS if c.pattern.search(question)), None)


def documents_use(condition: Condition, entries: list[KnowledgeEntry]) -> KnowledgeEntry | None:
    """The knowledge-base entry whose "uses" section mentions the condition, if there is one."""
    if condition.use is None:
        return None
    return next((e for e in entries if condition.use.search(e.sections.get("uses", ""))), None)


def documented_medicines(condition: Condition, catalog: MedicineCatalog) -> list[KnowledgeEntry]:
    found = (documents_use(condition, catalog.entries_for(mid)) for mid in condition.medicines)
    return [e for e in found if e is not None]
