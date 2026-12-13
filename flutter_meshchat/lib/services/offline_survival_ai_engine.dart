import 'dart:math' as math;

enum SurvivalLangPreference { auto, english, bengali }

class SurvivalAiAnswer {
  final String topicId;
  final String titleEn;
  final String titleBn;
  final List<String> stepsEn;
  final List<String> stepsBn;
  final String warningEn;
  final String warningBn;
  final String urgencyBadge;
  final bool showBengaliPrimary;
  final String matchedLanguageHint;

  const SurvivalAiAnswer({
    required this.topicId,
    required this.titleEn,
    required this.titleBn,
    required this.stepsEn,
    required this.stepsBn,
    required this.warningEn,
    required this.warningBn,
    required this.urgencyBadge,
    this.showBengaliPrimary = false,
    this.matchedLanguageHint = 'EN + বাংলা',
  });
}

class _Kw {
  final String term;
  final int weight;
  const _Kw(this.term, [this.weight = 2]);
}

class _SurvivalTopic {
  final String id;
  final String titleEn;
  final String titleBn;
  final String urgencyBadge;
  final List<_Kw> keywords;
  final List<String> triggerPhrases;
  final List<String> stepsEn;
  final List<String> stepsBn;
  final String warningEn;
  final String warningBn;

  const _SurvivalTopic({
    required this.id,
    required this.titleEn,
    required this.titleBn,
    required this.urgencyBadge,
    required this.keywords,
    this.triggerPhrases = const [],
    required this.stepsEn,
    required this.stepsBn,
    required this.warningEn,
    required this.warningBn,
  });
}

class OfflineSurvivalAiEngine {
  static const List<Map<String, String>> quickPrompts = [
    {
      'label': 'Snake / সাপের কামড়',
      'query': 'sapa katla ki korbo snake bite',
    },
    {
      'label': 'Bleeding / রক্তপাত',
      'query': 'rokto bondho bleeding wound',
    },
    {
      'label': 'Water / পানি বিশুদ্ধ',
      'query': 'pani poriskar water purify',
    },
    {
      'label': 'Fire / আগুন জ্বালানো',
      'query': 'agun jalano battery dia agun',
    },
    {
      'label': 'Wet Phone / ভেজা ফোন',
      'query': 'phone panite porle ki korbo electronic repair',
    },
    {
      'label': 'DIY Compass / কম্পাস',
      'query': 'compass banano magnet needle',
    },
    {
      'label': 'LED & Cell / সল্টওয়াটার সেল',
      'query': 'saltwater battery led beacon',
    },
    {
      'label': 'Gear Repair / তার-ফিল্টার',
      'query': 'field gear repair splice wire charcoal filter banano',
    },
    {
      'label': 'CPR & Drowning / সিপিআর',
      'query': 'panite dube gele cpr',
    },
    {
      'label': 'Fracture / হাড় ভাঙা',
      'query': 'har venge gele fracture splint',
    },
    {
      'label': 'Quake & Flood / ভূমিকম্প',
      'query': 'vumikompo bonna earthquake flood',
    },
    {
      'label': 'Burns / আগুন-পোড়া',
      'query': 'agune pure gele burn first aid',
    },
    {
      'label': 'Heatstroke / হিটস্ট্রোক',
      'query': 'gorom heatstroke dehydration saline',
    },
    {
      'label': 'Electric Shock / বিদ্যুৎ',
      'query': 'current electric shock lightning',
    },
    {
      'label': 'Shelter / আশ্রয়',
      'query': 'ashroy thanda emergency shelter',
    },
    {
      'label': 'Navigation / দিক নির্ণয়',
      'query': 'rasta harie gele dik compass',
    },
    {
      'label': 'Range & Solar / রেঞ্জ-সোলার',
      'query': 'range barano antenna solar charge dynamo battery backup',
    },
    {
      'label': 'SOS Signal / আয়না-ধোঁয়া',
      'query': 'uddharkarider signal mirror smoke ground to air',
    },
  ];

  static const Set<String> _stopwords = {
    'ki',
    'korbo',
    'koro',
    'kivabe',
    'kibhabe',
    'kemne',
    'kemon',
    'hole',
    'gele',
    'hoy',
    'hobe',
    'geche',
    'ache',
    'amar',
    'amake',
    'amra',
    'korte',
    'theke',
    'jonyo',
    'jonno',
    'kono',
    'কি',
    'করব',
    'করবো',
    'কিভাবে',
    'হলে',
    'গেলে',
    'how',
    'what',
    'when',
    'where',
    'the',
    'and',
    'for',
    'with',
    'can',
    'you',
    'please',
    'help',
  };

  static const Set<String> _banglishIndicators = {
    'saap',
    'shap',
    'sapa',
    'sape',
    'sap',
    'kamor',
    'kamrale',
    'kamorle',
    'katla',
    'katle',
    'katlo',
    'rokto',
    'rocto',
    'bondho',
    'thamao',
    'pani',
    'paani',
    'jol',
    'poriskar',
    'porishkar',
    'bishuddho',
    'fotabo',
    'futabo',
    'vumikompo',
    'bhumikompo',
    'bhumikampo',
    'bonna',
    'banya',
    'ghurnijhor',
    'jhor',
    'agun',
    'aagun',
    'pora',
    'pure',
    'foska',
    'har',
    'haar',
    'bhanga',
    'vanga',
    'bhenge',
    'venge',
    'mochkano',
    'dube',
    'duba',
    'doba',
    'panite',
    'shash',
    'nisshash',
    'nishwas',
    'niswas',
    'oggyan',
    'behush',
    'ashroy',
    'asroy',
    'thanda',
    'sheet',
    'brishti',
    'dik',
    'nirnoy',
    'dhrubotara',
    'dhruvotara',
    'surjo',
    'rasta',
    'poth',
    'hariye',
    'harie',
    'udhar',
    'uddhar',
    'uddharkarider',
    'bansi',
    'bashi',
    'gorom',
    'bijli',
    'biddut',
    'bojropat',
    'bajropat',
    'jalano',
    'jwalano',
    'dhorano',
    'dia',
    'diye',
    'banano',
    'banabo',
    'barano',
    'porle',
    'sui',
    'suye',
    'chumbok',
    'lobon',
    'tama',
    'jora',
    'bati',
    'ayna',
    'aina',
    'dhoa',
    'biman',
    'ki',
    'korbo',
    'kivabe',
    'kibhabe',
    'kemne',
    'hole',
    'gele',
    'bachao',
  };

  static const List<_SurvivalTopic> _topics = [
    _SurvivalTopic(
      id: 'snake_bite',
      titleEn: 'Snake Bite Emergency First Aid',
      titleBn: 'সাপে কামড়ালে জরুরি প্রাথমিক চিকিৎসা',
      urgencyBadge: 'CRITICAL MEDICAL',
      keywords: [
        _Kw('snake', 3),
        _Kw('saap', 3),
        _Kw('shap', 3),
        _Kw('sapa', 3),
        _Kw('sape', 3),
        _Kw('sap', 3),
        _Kw('cobra', 3),
        _Kw('viper', 3),
        _Kw('krait', 3),
        _Kw('venom', 3),
        _Kw('antivenom', 3),
        _Kw('bish', 2),
        _Kw('bis', 2),
        _Kw('bite', 2),
        _Kw('kamor', 2),
        _Kw('kamrale', 2),
        _Kw('kamorle', 2),
        _Kw('katla', 2),
        _Kw('katle', 2),
        _Kw('katlo', 2),
        _Kw('সাপ', 3),
        _Kw('সাপে', 3),
        _Kw('সাপের', 3),
        _Kw('কামড়', 2),
        _Kw('কামড়ালে', 3),
        _Kw('বিষ', 2),
      ],
      stepsEn: [
        'Keep the victim completely calm and still — panic or walking speeds up venom spread through lymph vessels.',
        'Remove rings, watches, bracelets, and tight clothing near the bite immediately before swelling begins.',
        'Immobilize the bitten limb with a loose splint at or slightly below heart level.',
        'Wash gently with clean water without scrubbing, note the time of bite, and evacuate immediately to a hospital with antivenom.',
      ],
      stepsBn: [
        'আক্রান্ত ব্যক্তিকে সম্পূর্ণ শান্ত ও স্থির রাখুন — হাঁটাচলা বা উত্তেজনায় শরীরে বিষ দ্রুত ছড়িয়ে পড়ে।',
        'জায়গা ফোলা শুরু হওয়ার আগেই কামড়ের স্থানের আংটি, ঘড়ি, চুড়ি বা টাইট কাপড় খুলে ফেলুন।',
        'কাঠ, বাঁশ বা শক্ত কাগজ দিয়ে হালকা স্প্লিন্ট বেঁধে কামড়ানো হাত বা পা নড়াচড়া বন্ধ রাখুন (হৃদপিণ্ডের সমান বা সামান্য নিচে)।',
        'সময় লিখে রাখুন, ঘষাঘষি না করে পরিষ্কার পানি দিয়ে আলতো ধুয়ে দ্রুত অ্যান্টিভেনমযুক্ত হাসপাতালে নিয়ে যান।',
      ],
      warningEn:
          'DO NOT cut the bite, suck out venom, tie a tight tourniquet, apply ice/herbs, or waste time on traditional charms.',
      warningBn:
          'ক্ষতস্থান কাটবেন না, মুখ দিয়ে বিষ চুষবেন না, শক্ত বাঁধন দেবেন না এবং ঝাড়ফুঁক বা গাছপালায় সময় নষ্ট করবেন না।',
    ),
    _SurvivalTopic(
      id: 'bleeding',
      titleEn: 'Severe Bleeding & Wound Control',
      titleBn: 'তীব্র রক্তপাত বন্ধ ও ক্ষত পরিচর্যা',
      urgencyBadge: 'CRITICAL TRAUMA',
      keywords: [
        _Kw('bleed', 3),
        _Kw('bleeding', 3),
        _Kw('blood', 3),
        _Kw('rokto', 3),
        _Kw('rocto', 3),
        _Kw('roktapat', 3),
        _Kw('bondho', 2),
        _Kw('thamao', 2),
        _Kw('cut', 2),
        _Kw('wound', 3),
        _Kw('gash', 3),
        _Kw('tourniquet', 3),
        _Kw('bandage', 2),
        _Kw('kata', 2),
        _Kw('kete', 2),
        _Kw('kate', 2),
        _Kw('chot', 2),
        _Kw('patti', 2),
        _Kw('রক্ত', 3),
        _Kw('রক্তপাত', 3),
        _Kw('কাটা', 2),
        _Kw('কেটে', 2),
        _Kw('ক্ষত', 3),
        _Kw('বন্ধ', 1),
      ],
      stepsEn: [
        'Press firmly and continuously directly over the wound using clean cloth, gauze, or sterile pad for at least 10 minutes.',
        'If blood soaks through, DO NOT lift or remove the first cloth — add another clean pad directly on top and press harder.',
        'Raise the injured arm or leg above heart level unless a bone fracture is suspected.',
        'Only for severe limb bleeding that refuses to stop with direct pressure: apply a 5 cm wide tourniquet 5–8 cm above the wound (never over a joint) and note the exact time.',
      ],
      stepsBn: [
        'পরিষ্কার কাপড় বা গজ দিয়ে ক্ষতস্থানের ওপর টানা অন্তত ১০ মিনিট শক্তভাবে সরাসরি চাপ দিয়ে ধরে রাখুন।',
        'কাপড় রক্তে ভিজে গেলেও সেটি সরাবেন না — ওপর দিয়ে আরেকটি পরিষ্কার কাপড় বসিয়ে চাপ চালিয়ে যান।',
        'হাড় ভাঙার লক্ষণ না থাকলে আহত হাত বা পা হৃদপিণ্ডের চেয়ে উঁচুতে তুলে ধরুন।',
        'চাপ দিয়েও প্রাণঘাতী রক্তপাত না থামলে ক্ষতের ৫–৮ সেমি ওপরে চওড়া কাপড় দিয়ে বাঁধন (tourniquet) দিন এবং বাঁধার সময় লিখে রাখুন।',
      ],
      warningEn:
          'DO NOT repeatedly lift the cloth to check clotting or use thin wire/rope as a tourniquet.',
      warningBn:
          'রক্ত জমাট বাঁধার সময় বারবার কাপড় তুলে দেখবেন না এবং সরু তার বা দড়ি দিয়ে কখনোই শক্ত বাঁধন দেবেন না।',
    ),
    _SurvivalTopic(
      id: 'cpr_drowning',
      titleEn: 'Drowning Rescue & Adult CPR',
      titleBn: 'পানিতে ডোবা ও অজ্ঞান রোগীর সিপিআর (CPR)',
      urgencyBadge: 'LIFE SAVING',
      keywords: [
        _Kw('cpr', 3),
        _Kw('drown', 3),
        _Kw('drowning', 3),
        _Kw('dube', 3),
        _Kw('duba', 3),
        _Kw('doba', 3),
        _Kw('panite', 2),
        _Kw('breath', 3),
        _Kw('breathing', 3),
        _Kw('shash', 3),
        _Kw('nisshash', 3),
        _Kw('nishwas', 3),
        _Kw('niswas', 3),
        _Kw('choke', 3),
        _Kw('unconscious', 3),
        _Kw('oggyan', 3),
        _Kw('oggan', 3),
        _Kw('behush', 3),
        _Kw('heart', 2),
        _Kw('pulse', 2),
        _Kw('ডুবে', 3),
        _Kw('ডুবা', 3),
        _Kw('ডোবা', 3),
        _Kw('শ্বাস', 3),
        _Kw('নিঃশ্বাস', 3),
        _Kw('অজ্ঞান', 3),
        _Kw('বেহুঁশ', 3),
        _Kw('সিপিআর', 3),
      ],
      triggerPhrases: [
        'panite duba',
        'panite dube',
        'nishwas bondho',
        'shash bondho',
        'cpr',
        'drowning rescue',
        'পানিতে ডুবা',
        'নিঃশ্বাস বন্ধ',
      ],
      stepsEn: [
        'Check Scene & Response: Pull victim safely onto firm flat ground, tap both shoulders, and shout loudly to check consciousness.',
        'Check Airway & Breathing (max 10s): Tilt head gently back, lift chin, look/listen/feel for normal chest rise and carotid neck pulse.',
        'Chest Compressions (30x): Place heel of one hand on center of chest, interlock other hand on top, lock elbows, and press 5–6 cm deep at 100–120 compressions/min (allowing full chest recoil).',
        'Rescue Breaths (2x) & Recovery: Pinch nose shut and give 2 slow 1-second breaths after every 30 compressions (critical for drowning). Once normal breathing resumes, roll into side Recovery Position and keep warm.',
      ],
      stepsBn: [
        'সাড়া পরীক্ষা: ডুবে যাওয়া ব্যক্তিকে দ্রুত শক্ত সমতল জায়গায় চিত করে শুইয়ে কাঁধে টোকা দিন ও জোরে ডাকুন।',
        'শ্বাস-প্রশ্বাস ও নাড়ি দেখা (সর্বোচ্চ ১০ সেকেন্ড): মাথা হালকা পেছনে হেলিয়ে থুতনি তুলুন এবং বুক উঠানামা করছে কি না বা গলার পাশে নাড়ি আছে কি না দেখুন।',
        'বুকে চাপ বা CPR (৩০ বার): বুকের মাঝখানে এক হাতের তালু রেখে অন্য হাত ওপরে আটকে কনুই সোজা রেখে মিনিটে ১০০–১২০ বার গতিতে ৫–৬ সেমি গভীর চাপ দিন।',
        'মুখে শ্বাস (২ বার) ও রিকভারি পজিশন: নাক চেপে ধরে প্রতি ৩০টি চাপের পর ২টি ১-সেকেন্ডের শ্বাস দিন। শ্বাস ফিরলে রোগীকে কাত করে শুইয়ে (Recovery Position) গরম রাখুন।',
      ],
      warningEn:
          'DO NOT waste critical seconds pressing the stomach to squeeze water out of a drowning victim — start rescue breaths + CPR immediately.',
      warningBn:
          'পানিতে ডোবা ব্যক্তির পেট চেপে পানি বের করার চেষ্টায় সময় নষ্ট করবেন না — সাথে সাথে মুখে শ্বাস ও সিপিআর শুরু করুন।',
    ),
    _SurvivalTopic(
      id: 'water',
      titleEn: 'Safe Drinking Water Purification',
      titleBn: 'জরুরি অবস্থায় নিরাপদ পানি বিশুদ্ধকরণ',
      urgencyBadge: 'SURVIVAL ESSENTIAL',
      keywords: [
        _Kw('water', 3),
        _Kw('pani', 3),
        _Kw('paani', 3),
        _Kw('jol', 3),
        _Kw('purify', 3),
        _Kw('poriskar', 3),
        _Kw('porishkar', 3),
        _Kw('bishuddho', 3),
        _Kw('bisuddho', 3),
        _Kw('boil', 3),
        _Kw('fotano', 3),
        _Kw('fotabo', 3),
        _Kw('futabo', 3),
        _Kw('filter', 2),
        _Kw('drink', 2),
        _Kw('thirst', 2),
        _Kw('pipasha', 2),
        _Kw('pipasa', 2),
        _Kw('saf', 2),
        _Kw('পানি', 3),
        _Kw('জল', 3),
        _Kw('বিশুদ্ধ', 3),
        _Kw('পরিষ্কার', 3),
        _Kw('ফোটানো', 3),
        _Kw('ফুটানো', 3),
      ],
      stepsEn: [
        'Let muddy water settle first, then filter through folded clean cotton cloth or layered charcoal, sand, and pebbles.',
        'Boiling (Best): Bring filtered clear water to a full rolling boil for at least 1 minute (3 minutes above 2,000m elevation).',
        'Bleach / Chlorine (Unscented 5–6% sodium hypochlorite ONLY): add 2 drops per liter of clear water (4 drops if cloudy), stir, and wait 30 minutes.',
        'Solar Disinfection (SODIS): Pour clear water into transparent plastic bottles and expose to strong direct sunlight for 6+ hours (2 days if cloudy).',
      ],
      stepsBn: [
        'ঘোলা বা বন্যার পানি পাত্রে রেখে ময়লা নিচে থিতিয়ে দিন এবং কয়েক ভাঁজ করা পরিষ্কার সুতি কাপড় দিয়ে ছেঁকে নিন।',
        'ফোটানো (সবচেয়ে নিরাপদ): ছাঁকা পানি পূর্ণভাবে টগবগ করে ফুটে ওঠার পর অন্তত ১ মিনিট (উঁচু পাহাড়ে ৩ মিনিট) ফুটিয়ে ঠান্ডা করে পান করুন।',
        'ব্লিচ/ট্যাবলেট পদ্ধতি: প্রতি লিটার পরিষ্কার পানিতে ২ ফোঁটা গন্ধহীন সাধারণ ব্লিচ (ঘোলা হলে ৪ ফোঁটা) মিশিয়ে ৩০ মিনিট পর পান করুন।',
        'আগুন না থাকলে স্বচ্ছ প্লাস্টিকের বোতলে ছাঁকা পানি ভরে অন্তত ৬ ঘণ্টা কড়া রোদে (SODIS) রাখুন।',
      ],
      warningEn:
          'DO NOT drink floodwater unboiled, seawater, urine, or water treated with scented/colored bleach.',
      warningBn:
          'বন্যার পানি না ফুটিয়ে বা শোধন না করে পান করবেন না এবং সুগন্ধি বা রঙিন ব্লিচ ব্যবহার করবেন না।',
    ),
    _SurvivalTopic(
      id: 'fracture',
      titleEn: 'Broken Bone & Fracture Splinting',
      titleBn: 'হাড় ভাঙা বা মচকালে করণীয় (স্প্লিন্ট)',
      urgencyBadge: 'MEDICAL FIRST AID',
      keywords: [
        _Kw('fracture', 3),
        _Kw('broken', 3),
        _Kw('bone', 3),
        _Kw('har', 3),
        _Kw('haar', 3),
        _Kw('haddi', 3),
        _Kw('bhanga', 3),
        _Kw('vanga', 3),
        _Kw('bhenge', 3),
        _Kw('venge', 3),
        _Kw('sprain', 3),
        _Kw('mochkano', 3),
        _Kw('mochke', 3),
        _Kw('splint', 3),
        _Kw('leg', 1),
        _Kw('arm', 1),
        _Kw('hath', 1),
        _Kw('spine', 2),
        _Kw('হাড়', 3),
        _Kw('হাড়', 3),
        _Kw('ভাঙা', 3),
        _Kw('ভেঙে', 3),
        _Kw('মচকানো', 3),
      ],
      stepsEn: [
        'Keep the injured bone in the exact position found — support both the joint above and below the fracture.',
        'Pad rigid splints (wooden stick, bamboo, rolled cardboard) with soft cloth before tying.',
        'Secure bandages snugly above and below the break — never tighten directly on top of the fracture site.',
        'Check fingers or toes every 15 minutes for warmth, color, and feeling; loosen immediately if cold, pale, or numb.',
      ],
      stepsBn: [
        'ভাঙা হাত বা পা সোজা করার চেষ্টা না করে যে অবস্থাতে আছে সেভাবেই স্থির রাখুন; ভাঙা স্থানের ওপরে ও নিচের গিঁট একসাথে আটকে দিন।',
        'কাঠ, বাঁশ বা শক্ত কার্ডবোর্ডে নরম কাপড় পেঁচিয়ে স্প্লিন্ট বানান।',
        'ভাঙা স্থানের ঠিক ওপরে নয়, বরং দুই পাশে হালকাভাবে কাপড় দিয়ে বেঁধে দিন।',
        'প্রতি ১৫ মিনিটে আঙুলগুলো ঠান্ডা বা অবশ হচ্ছে কি না দেখুন — অবশ মনে হলে বাঁধন সামান্য ঢিলা করুন।',
      ],
      warningEn:
          'DO NOT try to force a crooked bone straight, push protruding bone inside, or move anyone with suspected neck/back trauma unless immediate collapse/fire threatens.',
      warningBn:
          'বাঁকা হাড় টেনে সোজা করবেন না বা চামড়া ভেদ করা হাড় ভেতরে ঢোকাবেন না; ঘাড় বা মেরুদণ্ডে আঘাত সন্দেহ হলে রোগীকে নাড়াবেন না।',
    ),
    _SurvivalTopic(
      id: 'burns',
      titleEn: 'Burns & Smoke Inhalation Aid',
      titleBn: 'আগুনে পোড়া ও ধোঁয়ায় শ্বাসকষ্টের প্রাথমিক চিকিৎসা',
      urgencyBadge: 'URGENT MEDICAL',
      keywords: [
        _Kw('burn', 3),
        _Kw('burns', 3),
        _Kw('fire', 2),
        _Kw('scald', 3),
        _Kw('blister', 3),
        _Kw('smoke', 2),
        _Kw('pora', 3),
        _Kw('poda', 3),
        _Kw('pure', 3),
        _Kw('pureche', 3),
        _Kw('agun', 2),
        _Kw('foska', 3),
        _Kw('foshka', 3),
        _Kw('dhowa', 2),
        _Kw('dhoya', 2),
        _Kw('পোড়া', 3),
        _Kw('পুড়ে', 3),
        _Kw('আগুন', 2),
        _Kw('ফোস্কা', 3),
        _Kw('ধোঁয়া', 2),
      ],
      triggerPhrases: [
        'agune pure',
        'pure gele',
        'burn first aid',
        'আগুনে পুড়ে',
        'পোড়া চিকিৎসা',
      ],
      stepsEn: [
        'Extinguish flames immediately (Stop, Drop, and Roll) and move into clean fresh air away from smoke.',
        'Cool the burn gently under cool (not icy) clean running water for 15–20 minutes continuously.',
        'Remove rings, watches, and belts gently before swelling — leave any clothing stuck to burned skin in place.',
        'Cover loosely with clean non-stick wrap or sterile gauze and keep the victim warm.',
      ],
      stepsBn: [
        'কাপড়ে আগুন লাগলে দৌড়াবেন না — মাটিতে গড়াগড়ি দিয়ে আগুন নেভান এবং ধোঁয়া থেকে দূরে খোলা বাতাসে যান।',
        'পোড়া স্থানে বরফ নয়, বরং সাধারণ ঠান্ডা পরিষ্কার পানি টানা ১৫–২০ মিনিট ঢালুন।',
        'চামড়ার সাথে লেগে থাকা কাপড় টেনে তুলবেন না; শুধু ঘড়ি, আংটি বা গয়না খুলে ফেলুন।',
        'পরিষ্কার পাতলা প্লাস্টিক শিট বা নন-স্টিক গজে আলতো ঢেকে দ্রুত হাসপাতালে নিয়ে যান।',
      ],
      warningEn:
          'DO NOT pop blisters or apply toothpaste, butter, oil, turmeric, raw egg, or ice on burns.',
      warningBn:
          'ফোস্কা ফাটাবেন না এবং পোড়া জায়গায় টুথপেস্ট, তেল, মাখন, হলুদ, ডিম বা বরফ লাগাবেন না।',
    ),
    _SurvivalTopic(
      id: 'disaster',
      titleEn: 'Earthquake, Cyclone, Flood & Storm Safety',
      titleBn: 'ভূমিকম্প, ঘূর্ণিঝড়, বন্যা ও ঝড়-বজ্রপাত নিরাপত্তা',
      urgencyBadge: 'DISASTER PROTOCOL',
      keywords: [
        _Kw('earthquake', 3),
        _Kw('quake', 3),
        _Kw('vumikompo', 3),
        _Kw('bhumikompo', 3),
        _Kw('bhumikampo', 3),
        _Kw('vhumikompo', 3),
        _Kw('kampan', 2),
        _Kw('flood', 3),
        _Kw('bonna', 3),
        _Kw('banya', 3),
        _Kw('cyclone', 3),
        _Kw('ghurnijhor', 3),
        _Kw('ghurnijor', 3),
        _Kw('storm', 3),
        _Kw('thunderstorm', 3),
        _Kw('jhor', 3),
        _Kw('tufan', 3),
        _Kw('tsunami', 3),
        _Kw('landslide', 3),
        _Kw('rubble', 2),
        _Kw('ভূমিকম্প', 3),
        _Kw('ভুমিকম্প', 3),
        _Kw('বন্যা', 3),
        _Kw('ঘূর্ণিঝড়', 3),
        _Kw('ঝড়', 3),
        _Kw('বজ্রঝড়', 3),
        _Kw('দুর্যোগ', 2),
      ],
      triggerPhrases: [
        'ghurnijhor',
        'bonna',
        'vumikompo',
        'cyclone safety',
        'flood safety',
        'storm safety',
        'ঘূর্ণিঝড়',
        'বন্যা',
      ],
      stepsEn: [
        'Earthquake Indoors: DROP onto hands and knees, COVER head/neck under a strong table away from windows/shelves, HOLD ON until shaking stops; afterwards shut gas/power and take stairs (never elevators).',
        'Cyclone & Storm Shelter: Evacuate coastal/tin-roof homes BEFORE storm surge arrives; latch shutters, store drinking water + ORS + dry food + powerbank in waterproof bags, and stay away from glass windows.',
        'Flood Safety: Disconnect main electrical breaker before water enters, move to elevated concrete floors/shelters, and wait 30 minutes indoors after the last thunderclap for lightning hazards to pass.',
        'Trapped Under Debris: Cover nose/mouth with cloth, tap rhythmically 3 times on pipes/walls instead of shouting, and activate MeshChat SOS + Rescue Whistle.',
      ],
      stepsBn: [
        'ভূমিকম্প: শক্ত টেবিল বা বিমের নিচে বসে মাথা ও ঘাড় ঢেকে ধরুন (Drop, Cover, Hold On); কম্পন থামলে গ্যাস/বিদ্যুৎ বন্ধ করে সিঁড়ি দিয়ে খোলা মাঠে যান।',
        'ঘূর্ণিঝড়: জলোচ্ছ্বাস আসার আগেই পাকা আশ্রয়কেন্দ্রে যান; কাঁচের জানালা ও টিনের ছাউনি থেকে দূরে থাকুন এবং বিশুদ্ধ পানি, শুকনো খাবার ও পাওয়ার ব্যাংক জলরোধী ব্যাগে রাখুন।',
        'বন্যা ও বজ্রঝড়: ঘরে পানি ঢুকলে মেইন সুইচ বন্ধ করুন; স্রোতে নামবেন না এবং শেষ বজ্রপাতের পর অন্তত ৩০ মিনিট ঘরের ভেতর নিরাপদে থাকুন।',
        'ধ্বংসস্তূপে আটকে পড়লে: নাক-মুখ কাপড়ে ঢেকে পাইপ বা দেয়ালে ৩ বার করে টোকা দিন এবং MeshChat SOS বা বাঁশি চালু করুন।',
      ],
      warningEn:
          'DO NOT walk or drive through fast-moving floodwater, shelter under tin sheds/isolated trees in lightning, or approach fallen power lines.',
      warningBn:
          'স্রোতযুক্ত বন্যার পানিতে নামবেন না, ঝড়-বজ্রপাতে টিনের ছাউনি বা একা গাছের নিচে দাঁড়াবেন না এবং ছেঁড়া বৈদ্যুতিক তার থেকে দূরে থাকুন।',
    ),
    _SurvivalTopic(
      id: 'heatstroke',
      titleEn: 'Heatstroke, Dehydration & ORS Care',
      titleBn: 'হিটস্ট্রোক, পানিশূন্যতা ও খাবার স্যালাইন',
      urgencyBadge: 'URGENT MEDICAL',
      keywords: [
        _Kw('heatstroke', 3),
        _Kw('sunstroke', 3),
        _Kw('dehydration', 3),
        _Kw('dehydrated', 3),
        _Kw('ors', 3),
        _Kw('saline', 3),
        _Kw('heat', 2),
        _Kw('gorom', 3),
        _Kw('garmi', 3),
        _Kw('ghama', 2),
        _Kw('rod', 2),
        _Kw('হিটস্ট্রোক', 3),
        _Kw('পানিশূন্যতা', 3),
        _Kw('স্যালাইন', 3),
        _Kw('গরম', 3),
        _Kw('রোদ', 2),
      ],
      stepsEn: [
        'Move the person immediately out of sun into shade or a cool breezy area and loosen outer clothing.',
        'Cool rapidly using wet cloths, fan, or misting cool water on neck, armpits, groin, and head.',
        'If fully awake and not vomiting: give small frequent sips of ORS (clean water + pinch of salt + sugar).',
        'Homemade Emergency ORS: Mix 1 liter clean boiled/filtered water + 6 level teaspoons sugar + 1/2 level teaspoon salt until dissolved.',
      ],
      stepsBn: [
        'আক্রান্ত ব্যক্তিকে দ্রুত রোদ থেকে ছায়াযুক্ত ও বাতাস চলাচলকারী স্থানে সরিয়ে নিন এবং টাইট জামাকাপড় ঢিলা করে দিন।',
        'ঘাড়, বগল, কুঁচকি ও মাথায় ভেজা কাপড় দিয়ে দ্রুত শরীরের তাপমাত্রা কমান এবং বাতাস করুন।',
        'রোগী সম্পূর্ণ সজাগ থাকলে ও বমি না করলে অল্প অল্প করে বারবার খাবার স্যালাইন (ORS) বা পরিষ্কার পানি পান করান।',
        'ঘরোয়া জরুরি স্যালাইন: ১ লিটার বিশুদ্ধ পানিতে ৬ চা-চামচ চিনি ও আধা চা-চামচ লবণ ভালোভাবে গুলে পান করান।',
      ],
      warningEn:
          'DO NOT force liquids into someone who is confused, drowsy, vomiting, or unconscious (choking risk).',
      warningBn:
          'রোগী অজ্ঞান, অস্থির বা বমি করলে জোর করে মুখে পানি বা স্যালাইন দেবেন না।',
    ),
    _SurvivalTopic(
      id: 'electric_lightning',
      titleEn: 'Electric Shock & Lightning Storm Safety',
      titleBn: 'বিদ্যুৎস্পৃষ্ট হওয়া ও বজ্রপাত থেকে সুরক্ষা',
      urgencyBadge: 'CRITICAL SAFETY',
      keywords: [
        _Kw('electric', 3),
        _Kw('shock', 3),
        _Kw('lightning', 3),
        _Kw('thunder', 3),
        _Kw('current', 3),
        _Kw('wire', 2),
        _Kw('bijli', 3),
        _Kw('biddut', 3),
        _Kw('bojropat', 3),
        _Kw('bajropat', 3),
        _Kw('bojro', 3),
        _Kw('thada', 2),
        _Kw('বিদ্যুৎ', 3),
        _Kw('কারেন্ট', 3),
        _Kw('বজ্রপাত', 3),
        _Kw('বজ্র', 3),
        _Kw('তার', 1),
      ],
      triggerPhrases: [
        'bojropat',
        'lightning safety',
        'electric shock',
        'current lagle',
        'বজ্রপাত',
      ],
      stepsEn: [
        'Electric Shock: NEVER touch the victim while connected to live power. Turn off the main breaker first or push the wire away using dry wood/plastic standing on dry rubber/wood.',
        'Once power is off: check breathing & pulse immediately, begin CPR if unresponsive and not breathing, and cool electrical entry/exit burns cleanly.',
        'Lightning Storm Outdoors: Move immediately away from open fields, water bodies, metal fences, and tall isolated trees into a sturdy building or hard-top metal car.',
        'If caught in the open with hair standing/tingling: crouch low on balls of feet, keep feet together, cover ears, and keep hands off the ground.',
      ],
      stepsBn: [
        'বিদ্যুৎস্পৃষ্ট হলে: আক্রান্ত ব্যক্তিকে খালি হাতে স্পর্শ করবেন না। আগে মেইন সুইচ বন্ধ করুন অথবা শুকনো কাঠ/প্লাস্টিকের ওপর দাঁড়িয়ে শুকনো লাঠি দিয়ে তার সরান।',
        'বিদ্যুৎ বিচ্ছিন্ন হওয়ার পর শ্বাস-প্রশ্বাস পরীক্ষা করুন — শ্বাস না থাকলে দ্রুত সিপিআর শুরু করুন এবং পোড়া স্থানে ঠান্ডা পরিষ্কার পানি ঢালুন।',
        'বজ্রপাতের সময়: খোলা মাঠ, জলাশয়, টিনের ছাউনি বা উঁচু একা গাছের নিচে থাকবেন না; পাকা ভবন বা গাড়ির ভেতরে আশ্রয় নিন।',
        'খোলা জায়গায় আটকে পড়লে: পায়ের পাতা একত্রে রেখে উবু হয়ে বসুন, হাত দিয়ে কান ঢাকুন এবং শরীর মাটিতে শোয়ানো থেকে বিরত থাকুন।',
      ],
      warningEn:
          'DO NOT touch anyone in contact with high-voltage/downed utility lines or use wet materials to move live wires.',
      warningBn:
          'ছেঁড়া হাই-ভোল্টেজ তার বা পানির ভেতর বিদ্যুৎ সংযোগের কাছে যাবেন না এবং ভেজা লাঠি ব্যবহার করবেন না।',
    ),
    _SurvivalTopic(
      id: 'shelter',
      titleEn: 'Emergency Shelter & Cold / Hypothermia',
      titleBn: 'জরুরি আশ্রয় তৈরি ও অতিরিক্ত ঠান্ডা/হাইপোথার্মিয়া প্রতিরোধ',
      urgencyBadge: 'SURVIVAL ESSENTIAL',
      keywords: [
        _Kw('shelter', 3),
        _Kw('cold', 3),
        _Kw('hypothermia', 3),
        _Kw('wet', 2),
        _Kw('rain', 2),
        _Kw('warm', 2),
        _Kw('tent', 3),
        _Kw('ashroy', 3),
        _Kw('asroy', 3),
        _Kw('thanda', 3),
        _Kw('sheet', 3),
        _Kw('shit', 2),
        _Kw('brishti', 3),
        _Kw('bristi', 3),
        _Kw('tabu', 3),
        _Kw('আশ্রয়', 3),
        _Kw('শীত', 3),
        _Kw('ঠান্ডা', 3),
        _Kw('বৃষ্টি', 3),
        _Kw('তাঁবু', 3),
      ],
      stepsEn: [
        'Choose high, dry ground clear of dry riverbeds (flash flood hazard), dead hanging branches, and landslide slopes.',
        'Insulate from cold earth first: pile 10+ cm of dry leaves, cardboard, grass, or mats beneath you.',
        'Keep wind-blocking tarp or lean-to shelter compact to retain body warmth and block rain runoff with a small outer trench.',
        'Hypothermia: Replace wet clothes with dry layers, cover head/neck, wrap warmly, and give warm sweet fluids if alert.',
      ],
      stepsBn: [
        'শুকনো নদীখাত, মরা গাছের ডাল বা পাহাড় ধসের ঢাল এড়িয়ে উঁচু ও শুষ্ক জায়গায় আশ্রয় নিন।',
        'মাটির ঠান্ডা থেকে বাঁচতে নিচে অন্তত ৪ ইঞ্চি পুরু শুকনো পাতা, কার্ডবোর্ড বা চট বিছিয়ে দিন।',
        'বাতাস ও বৃষ্টির বিপরীত দিকে মুখ করে ছোট ত্রিপল বা ডালপালা দিয়ে আশ্রয় বানান এবং চারপাশে পানি বেরোনোর ছোট নালা কাটুন।',
        'অতিরিক্ত ঠান্ডায় শরীর কাঁপলে দ্রুত ভেজা কাপড় বদলে শুকনো কাপড় পরান, মাথা ও গলা ঢেকে উষ্ণ পানীয় দিন।',
      ],
      warningEn:
          'DO NOT burn charcoal or fuel stoves inside a closed room or tent (fatal Carbon Monoxide hazard).',
      warningBn:
          'বদ্ধ ঘর বা তাঁবুর ভেতর কয়লা বা গ্যাসের চুলা জ্বালাবেন না (প্রাণঘাতী কার্বন মনোক্সাইড বিষক্রিয়া হতে পারে)।',
    ),
    _SurvivalTopic(
      id: 'navigation',
      titleEn: 'Night Sky & Sun Navigation Without Compass',
      titleBn: 'কম্পাস ছাড়া সূর্য ও রাতের তারা দেখে দিক নির্ণয়',
      urgencyBadge: 'FIELD NAVIGATION',
      keywords: [
        _Kw('navigate', 3),
        _Kw('navigation', 3),
        _Kw('compass', 2),
        _Kw('kompas', 2),
        _Kw('north', 2),
        _Kw('south', 2),
        _Kw('east', 2),
        _Kw('west', 2),
        _Kw('direction', 3),
        _Kw('lost', 3),
        _Kw('sun', 3),
        _Kw('surjo', 3),
        _Kw('star', 3),
        _Kw('stars', 3),
        _Kw('polaris', 3),
        _Kw('dhrubotara', 3),
        _Kw('dhruvotara', 3),
        _Kw('sky', 2),
        _Kw('dik', 3),
        _Kw('nirnoy', 3),
        _Kw('rasta', 3),
        _Kw('poth', 3),
        _Kw('hariye', 3),
        _Kw('harie', 3),
        _Kw('uttor', 2),
        _Kw('দিক', 3),
        _Kw('নির্ণয়', 3),
        _Kw('ধ্রুবতারা', 3),
        _Kw('সূর্য', 3),
        _Kw('তারা', 2),
        _Kw('রাস্তা', 3),
        _Kw('হারিয়ে', 3),
        _Kw('উত্তর', 2),
      ],
      triggerPhrases: [
        'dik nirnoy',
        'dhrubotara',
        'north star',
        'sun direction',
        'night sky navigation',
        'without compass',
        'দিক নির্ণয়',
        'ধ্রুবতারা',
      ],
      stepsEn: [
        'Shadow-Stick Method (Day): Plant a straight 1m stick upright on level ground and mark its shadow tip (West). Wait 15–20 minutes and mark the new shadow tip (East). Draw a line from West to East; stand facing East -> True North is to your left.',
        'Sun Arc & Watch Method: In the Northern Hemisphere (including Bangladesh), sun rises East, arcs slightly South at midday, and sets West. With an analog watch face, point the hour hand at the sun — halfway between the hour hand and 12 o\'clock points roughly South.',
        'North Star at Night (Polaris / ধ্রুবতারা): Find the 7-star Big Dipper (সপ্তর্ষিমণ্ডল) bowl; follow the two outer pointer stars straight across ~5x their gap to reach Polaris at the tail tip of Little Dipper = True North (within 1°).',
        'Orion\'s Belt Fallback: If northern sky is cloudy, Orion\'s 3 bright belt stars rise nearly due East and set nearly due West; downhill streams also generally lead toward towns/roads.',
      ],
      stepsBn: [
        'ছায়া-কাঠি পদ্ধতি (দিনে): সমতল মাটিতে একটি সোজা কাঠি পুঁতে ছায়ার মাথায় পাথর রাখুন (পশ্চিম)। ১৫–২০ মিনিট পর সরে যাওয়া নতুন ছায়ার মাথায় চিহ্ন দিন (পূর্ব)। পূর্ব দিকে মুখ করলে বাম হাত ঠিক উত্তর দিক।',
        'সূর্যের গতিপথ ও ঘড়ি পদ্ধতি: সূর্য পূর্বে ওঠে, দুপুরে দক্ষিণ দিকে হেলে থাকে এবং পশ্চিমে অস্ত যায়। কাঁটার ঘড়ির ঘণ্টা কাঁটা সূর্যের দিকে ধরলে, ঘণ্টা কাঁটা ও ১২-এর মাঝখানের দিক হলো দক্ষিণ।',
        'রাতের আকাশে ধ্রুবতারা (North Star): আকাশের উত্তর দিকে ৭টি তারার সপ্তর্ষিমণ্ডল (Big Dipper) খুঁজে এর সামনের দুটি তারা বরাবর ৫ গুণ সোজা দূরে উজ্জ্বল ধ্রুবতারা পাবেন — এটিই প্রায় নিখুঁত উত্তর দিক।',
        'মেঘ থাকলে: কালপুরুষ (Orion)-এর সারিবদ্ধ ৩টি উজ্জ্বল তারা প্রায় পূর্ব দিকে ওঠে ও পশ্চিমে অস্ত যায়; আর পাহাড়ি ঝরনা নিচের দিকে অনুসরণ করলে সাধারণত লোকালয় পাওয়া যায়।',
      ],
      warningEn:
          'Stay put if injured or in thick fog/darkness; use MeshChat Tactical Radar to broadcast bearings and avoid walking off cliffs or rivers.',
      warningBn:
          'আহত অবস্থায় বা ঘন কুয়াশা/অন্ধকারে ঝুঁকি নিয়ে না হেঁটে নিরাপদ জায়গায় অবস্থান করুন ও MeshChat রাডারে অবস্থান জানান।',
    ),
    _SurvivalTopic(
      id: 'signaling',
      titleEn: 'Emergency Signaling (Smoke, Mirror & Ground-to-Air)',
      titleBn: 'উদ্ধার সংকেত (ধোঁয়া, আয়না প্রতিফলন ও গ্রাউন্ড-টু-এয়ার)',
      urgencyBadge: 'RESCUE SIGNAL',
      keywords: [
        _Kw('sos', 3),
        _Kw('signal', 3),
        _Kw('singal', 3),
        _Kw('morse', 3),
        _Kw('whistle', 3),
        _Kw('mirror', 3),
        _Kw('ayna', 3),
        _Kw('aina', 3),
        _Kw('smoke', 3),
        _Kw('dhoa', 3),
        _Kw('dhoya', 3),
        _Kw('dhowa', 3),
        _Kw('ground', 3),
        _Kw('air', 3),
        _Kw('helicopter', 3),
        _Kw('heli', 2),
        _Kw('biman', 3),
        _Kw('bansi', 3),
        _Kw('bashi', 3),
        _Kw('flashlight', 3),
        _Kw('torch', 3),
        _Kw('flash', 2),
        _Kw('rescue', 3),
        _Kw('udhar', 3),
        _Kw('uddhar', 3),
        _Kw('uddharkarider', 3),
        _Kw('bachao', 3),
        _Kw('alo', 2),
        _Kw('bipad', 2),
        _Kw('bipod', 2),
        _Kw('সিগন্যাল', 3),
        _Kw('সংকেত', 3),
        _Kw('উদ্ধার', 3),
        _Kw('উদ্ধারকারী', 3),
        _Kw('আয়না', 3),
        _Kw('ধোঁয়া', 3),
        _Kw('বাঁশি', 3),
        _Kw('টর্চ', 3),
        _Kw('এসওএস', 3),
        _Kw('বাঁচাও', 3),
      ],
      triggerPhrases: [
        'uddharkarider signal',
        'udhar signal',
        'mirror signal',
        'smoke signal',
        'ground to air',
        'sos signal',
        'ayna signal',
        'ধোঁয়া সংকেত',
        'আয়না সংকেত',
        'উদ্ধার সংকেত',
      ],
      stepsEn: [
        'Mirror Sun Reflection (Visible 15+ km): Hold a mirror, shiny foil, or phone screen near your eye, make a "V" with two fingers aimed toward a distant plane/boat, and sweep sunlight flash 3 times across your V-fingers.',
        'Daytime Smoke Signal: Light 3 signal fires in a wide triangle (15m apart). Once burning hot, pile green wet leaves, moss, or damp grass on top for dense WHITE smoke (or small plastic/rubber ONLY if dark background/snow requires BLACK smoke).',
        'Ground-to-Air Rescue Symbols (>= 3 meters tall in clearings using bright cloth, rocks, or trenches): "V" = Require Assistance | "X" = Require Medical Help | "SOS" = Distress | "→" = Moving This Direction.',
        'Night & Rubble Signaling: Flash Morse SOS (... --- ...) and blast the 3.2–3.4 kHz Rescue Whistle inside MeshChat Survival Tools in sets of 3 every minute.',
      ],
      stepsBn: [
        'আয়না বা রোদ প্রতিফলন সংকেত (১৫+ কিমি দূর থেকে দেখা যায়): চোখের সামনে আয়না বা চকচকে ফোনের স্ক্রিন ধরে অন্য হাতের দুই আঙুল দিয়ে "V" বানিয়ে বিমান/নৌকার দিকে তাক করুন এবং রোদের ঝলকানি ৩ বার করে ফেলুন।',
        'দিনের ধোঁয়া সংকেত: খোলা জায়গায় ত্রিভুজ আকারে ৩টি আগুন জ্বালিয়ে গরম হলে ওপরে কাঁচা সবুজ পাতা, ঘাস বা ভেজা ডাল দিন — এতে ঘন সাদা ধোঁয়া উড়বে যা দূর থেকে সহজে দেখা যায়।',
        'গ্রাউন্ড-টু-এয়ার প্রতীক (খোলা মাঠে পাথর, গাছের ডাল বা উজ্জ্বল কাপড় দিয়ে অন্তত ১০ ফুট বড় করে): "V" = সাহায্য প্রয়োজন | "X" = জরুরি চিকিৎসা প্রয়োজন | "SOS" = চরম বিপদ | "→" = এই দিকে যাচ্ছি।',
        'রাত বা ধ্বংসস্তূপে: MeshChat-এর "Morse & Whistle" থেকে স্বয়ংক্রিয় মর্স টর্চ (... --- ...) এবং প্রতি মিনিটে ৩ বার করে ৩.২–৩.৪ kHz বাঁশির সংকেত দিন।',
      ],
      warningEn:
          'Never flash mirrors directly into low-flying aircraft cockpits during landing approach (brief 3-flash sweeps only), and keep signal fires cleared of dry brush.',
      warningBn:
          'বিমান বা হেলিকপ্টার খুব কাছে এলে পাইলটের চোখে টানা আলো ফেলবেন না (শুধু ৩ বার সংক্ষিপ্ত ঝলক দিন) এবং আগুনের চারপাশ পরিষ্কার রাখুন।',
    ),
    _SurvivalTopic(
      id: 'fire_starting',
      titleEn: 'Fire Starting Without Matches (Battery & Solar)',
      titleBn: 'দিয়াশলাই ছাড়া আগুন জ্বালানো (ব্যাটারি ও সূর্যের আলো)',
      urgencyBadge: 'SURVIVAL ENGINEERING',
      keywords: [
        _Kw('fire', 2),
        _Kw('matches', 3),
        _Kw('match', 3),
        _Kw('lighter', 3),
        _Kw('tinder', 3),
        _Kw('spark', 3),
        _Kw('battery', 3),
        _Kw('aa', 2),
        _Kw('aaa', 2),
        _Kw('foil', 3),
        _Kw('wrapper', 2),
        _Kw('wool', 2),
        _Kw('solar', 3),
        _Kw('magnifier', 3),
        _Kw('magnifying', 3),
        _Kw('lens', 3),
        _Kw('eyeglass', 2),
        _Kw('bottle', 2),
        _Kw('waterproof', 2),
        _Kw('agun', 3),
        _Kw('jalano', 3),
        _Kw('jwalano', 3),
        _Kw('dhorano', 3),
        _Kw('deshlai', 3),
        _Kw('diashlai', 3),
        _Kw('tula', 2),
        _Kw('kagoj', 2),
        _Kw('আগুন', 3),
        _Kw('জ্বালানো', 3),
        _Kw('ধরানো', 3),
        _Kw('দিয়াশলাই', 3),
        _Kw('ব্যাটারি', 2),
        _Kw('আতশকাচ', 3),
      ],
      triggerPhrases: [
        'agun jalano',
        'agun jwalano',
        'agun dhorano',
        'battery dia agun',
        'battery diye agun',
        'fire starting',
        'without matches',
        'match chara agun',
        'আগুন জ্বালানো',
        'ব্যাটারি দিয়ে আগুন',
      ],
      stepsEn: [
        'AA/AAA Foil Spark Ignition: Cut a gum/chocolate foil strip into an hourglass shape (very thin 2 mm waist in the middle). Place dry cotton/lint tinder against the thin waist, then press the two wide ends across (+) and (-) terminals of an AA/AAA alkaline battery wearing dry cloth/gloves — the thin bridge heats red-hot and ignites tinder within seconds.',
        'Thin Wire / Fine Steel Wool: Touch fine steel wool (grade 0000) or a single thin copper hair-strand wrapped briefly across a 1.5V–3V AA/AAA battery pair onto bone-dry shredded tinder; pull the battery away immediately once glowing.',
        'Solar Lens Fire: Fill a clear round plastic water bottle (or use farsighted reading glasses/magnifying lens) and angle it in bright midday sun to focus a tiny razor-sharp bright point onto dark charred cloth, dry coconut husk dust, or fine dry paper until smoke rises, then blow gently.',
        'Wet-Weather Fire Keeping: Scrape damp bark off dead standing branches to shave dry inner heartwood curls; build an elevated dry platform of sticks over wet ground, protect tinder with candle wax/petroleum jelly cotton balls, and pre-stack dry kindling.',
      ],
      stepsBn: [
        'ব্যাটারি ও ফয়েল পদ্ধতি (AA/AAA): চুইংগাম বা চকলেটের পাতলা ফয়েল লম্বা করে কেটে মাঝখানটা সরু (২ মিমি চিকন) করুন। সরু অংশে শুকনো তুলা বা টিস্যু ধরে শুকনো কাপড়/গ্লাভস হাতে ফয়েলের দুই প্রান্ত AA/AAA ব্যাটারির (+) ও (-) প্রান্তে চাপ দিন — সরু মাঝখান লাল হয়ে মুহূর্তেই আগুন ধরে যাবে।',
        'সরু তার বা স্টিল উল: ১.৫–৩ ভোল্ট AA/AAA ব্যাটারির দুই প্রান্তে চিকন স্টিল উল (বা খুব সরু একটি তামার সুতা) আলতো ঠেকিয়ে শুকনো তুলো বা কাঠের গুঁড়ায় আগুন ধরান; স্ফুলিঙ্গ ধরামাত্রই ব্যাটারি সরিয়ে নিন।',
        'সূর্যের আলো ও বোতল/লেন্স: পরিষ্কার গোল প্লাস্টিকের বোতলে স্বচ্ছ পানি ভরে বা আতশকাচ/চশমার লেন্স কড়া রোদে ধরে আলোর বিন্দু কালো শুকনো কাগজ, কয়লার গুঁড়া বা তুলোয় ফেলুন — ধোঁয়া উঠলে আলতো ফুঁ দিন।',
        'বৃষ্টি ও ভেজা পরিবেশে টিকে থাকা: ভেজা মাটির বদলে শুকনো ডালের উঁচু মাচা বানান, ভেজা কাঠের বাইরের ছাল চেঁছে ভেতরের শুকনো কাঠ চিরে নিন এবং ভেসেলিন/মোম মাখানো তুলা ব্যবহার করুন।',
      ],
      warningEn:
          'CRITICAL LITHIUM WARNING: NEVER short-circuit, crush, or puncture phone/powerbank Li-ion or Li-Po batteries to start a fire — they can explode violently in flames and release toxic hydrofluoric gas. Use ONLY common AA/AAA alkaline cells briefly.',
      warningBn:
          'সতর্কতা (লিথিয়াম ব্যাটারি): ফোন বা পাওয়ার ব্যাংকের লিথিয়াম ব্যাটারি শর্ট-সার্কিট বা ছিদ্র করে কখনোই আগুন ধরাবেন না — এটি ভয়াবহভাবে বিস্ফোরিত হতে পারে ও বিষাক্ত ধোঁয়া ছড়ায়। শুধু সাধারণ AA/AAA ব্যাটারি ব্যবহার করুন।',
    ),
    _SurvivalTopic(
      id: 'electronics_recovery',
      titleEn: 'Wet Phone Recovery, USB 5V & Electronics Repair',
      titleBn: 'ভেজা ফোন উদ্ধার, জরুরি USB 5V ও ইলেকট্রনিক্স মেরামত',
      urgencyBadge: 'ELECTRONICS REPAIR',
      keywords: [
        _Kw('phone', 3),
        _Kw('mobile', 3),
        _Kw('panite', 2),
        _Kw('wet', 3),
        _Kw('repair', 3),
        _Kw('electronic', 3),
        _Kw('electronics', 3),
        _Kw('powerbank', 3),
        _Kw('usb', 3),
        _Kw('5v', 3),
        _Kw('series', 3),
        _Kw('parallel', 3),
        _Kw('short', 2),
        _Kw('porle', 2),
        _Kw('bheja', 3),
        _Kw('veja', 3),
        _Kw('ফোন', 3),
        _Kw('মোবাইল', 3),
        _Kw('ভেজা', 3),
        _Kw('ইলেকট্রনিক্স', 3),
        _Kw('পাওয়ার ব্যাংক', 3),
        _Kw('মেরামত', 2),
      ],
      triggerPhrases: [
        'phone panite porle',
        'panite porle ki korbo',
        'electronic repair',
        'electronics repair',
        'water damaged phone',
        'usb 5v',
        'ফোন পানিতে পড়লে',
      ],
      stepsEn: [
        'Water-Damaged Phone / Radio Recovery: Hold Power to shut OFF IMMEDIATELY (do NOT test screen or plug in a charger!). Remove case, SIM/SD tray, and battery if removable; shake water gently out of ports and blot dry.',
        'Moisture Drying (Avoid Shorts): Place device upright in warm dry airflow (fan or shaded breeze) with silica gel packets for 24–48 hours. Never use high-heat hairdryers or rice starch dust inside ports.',
        'Emergency Power (Series/Parallel & 5V USB): Series (+ to -) adds voltage (4x 1.5V AA = 6V; 3x = 4.5V emergency trickle). Parallel (+ to +, - to -) adds capacity at the SAME voltage. On an old USB cable: RED = +5V, BLACK = GND (0V) — strip and tape off unused Green/White data wires.',
        'Corroded Contacts Cleanup: Clean green/white oxidation off battery springs using a dry pencil eraser or cotton swab lightly dampened with isopropyl alcohol before testing.',
      ],
      stepsBn: [
        'পানিতে পড়া ফোন/রেডিও উদ্ধার: সাথে সাথে সুইচ সম্পূর্ণ বন্ধ করুন (চালু আছে কি না পরীক্ষা করবেন না বা চার্জার লাগাবেন না!)। কভার, সিম ট্রে ও সম্ভব হলে ব্যাটারি খুলে পোর্ট নিচের দিকে ঝাঁকিয়ে পানি বের করুন।',
        'শর্ট সার্কিট এড়িয়ে শুকানো: চালের গুঁড়া পোর্টে ঢুকতে পারে ও গরম হেয়ারড্রায়ারে সার্কিট গলে যায় — তাই ছায়ায় পাখার বাতাসে বা সিলিকা জেল প্যাকেটের সাথে ২৪–৪৮ ঘণ্টা শুকাতে দিন।',
        'জরুরি পাওয়ার ও USB 5V: সিরিজে (+ থেকে -) ভোল্টেজ বাড়ে এবং প্যারালালে (+/+ ও -/-) ক্ষমতা বাড়ে। পুরনো USB ক্যাবলের লাল তার = +5V এবং কালো তার = GND; সবুজ/সাদা ডেটা তার আলাদা মুড়িয়ে রাখুন।',
        'জং পরিষ্কার: ব্যাটারির পিনে সবুজ বা সাদা মরিচা জমলে পেন্সিল রাবার বা অ্যালকোহল-ভেজা তুলো দিয়ে আলতো পরিষ্কার করে শুকিয়ে নিন।',
      ],
      warningEn:
          'LITHIUM & CIRCUIT CAUTION: NEVER charge or jump-start a swollen, hot, hissing, or internally wet Li-ion/Li-Po battery or power bank. Verify RED (+5V) vs BLACK (GND) polarity before powering devices.',
      warningBn:
          'সতর্কতা: ফোলা, অতিরিক্ত গরম বা ভেজা লিথিয়াম ব্যাটারি/পাওয়ার ব্যাংকে কখনোই চার্জ দেবেন না এবং সংযোগের আগে লাল (+5V) ও কালো (GND) তার যাচাই করুন।',
    ),
    _SurvivalTopic(
      id: 'range_solar_dynamo',
      titleEn: 'Wi-Fi / Radio Range Booster & Solar / Dynamo Charging',
      titleBn: 'ওয়াইফাই/রেডিও রেঞ্জ বৃদ্ধি ও সোলার/ডায়নামো জরুরি চার্জিং',
      urgencyBadge: 'COMMS & POWER',
      keywords: [
        _Kw('range', 3),
        _Kw('barano', 3),
        _Kw('booster', 3),
        _Kw('antenna', 3),
        _Kw('reflector', 3),
        _Kw('wifi', 3),
        _Kw('radio', 3),
        _Kw('mesh', 2),
        _Kw('solar', 3),
        _Kw('dynamo', 3),
        _Kw('crank', 3),
        _Kw('motor', 3),
        _Kw('panel', 3),
        _Kw('charge', 3),
        _Kw('charging', 3),
        _Kw('backup', 3),
        _Kw('battery', 2),
        _Kw('aluminum', 2),
        _Kw('foil', 2),
        _Kw('ওয়াইফাই', 3),
        _Kw('রেঞ্জ', 3),
        _Kw('অ্যান্টেনা', 3),
        _Kw('সোলার', 3),
        _Kw('ডায়নামো', 3),
        _Kw('চার্জ', 3),
        _Kw('চার্জিং', 3),
        _Kw('ব্যাকআপ', 3),
      ],
      triggerPhrases: [
        'range barano',
        'wifi range',
        'radio range',
        'solar charge',
        'hand crank',
        'dynamo',
        'battery backup',
        'diy antenna',
        'foil reflector',
        'সোলার চার্জ',
        'রেঞ্জ বাড়ানো',
        'ব্যাটারি ব্যাকআপ',
      ],
      stepsEn: [
        'DIY Parabolic Signal Booster (2x–3x Range): Cut a clean soda can or fold thick cardboard wrapped smoothly in aluminum foil into a curved parabolic dish; place it 5–8 cm behind a phone, hotspot router, or walkie-talkie antenna aimed toward your teammates.',
        'Line-of-Sight & Relay Node: Radio/Wi-Fi waves drop sharply through concrete walls and wet trees — elevate devices onto rooftops/balconies/trees, keep MeshChat Extender ON on a mid-point phone, and reduce clutter between nodes.',
        'Emergency Solar Charging: Angle any solar panel directly perpendicular to sunlight, and keep the phone or power bank shaded UNDER the panel — direct sun heat shuts down lithium charging or swells batteries.',
        'Hand-Crank Dynamo / Salvaged Motor Power: Spin a salvaged 6V–12V brushed DC motor (from a cordless drill, printer, or fan) with a manual crank handle through a blocking diode and 5V USB buck regulator (or charge a sacrificial NiMH/powerbank buffer first, never raw unregulated spikes straight into a phone).',
      ],
      stepsBn: [
        'ফয়েল/ক্যান প্যারাবোলিক রেঞ্জ বুস্টার: কোকের ক্যান কেটে চকচকে পাত বা শক্ত কার্ডবোর্ডে অ্যালুমিনিয়াম ফয়েল মুড়িয়ে বাঁকা ডিশের মতো বানান এবং ফোন, রাউটার বা ওয়াকি-টকির অ্যান্টেনার ৫–৮ সেমি পেছনে রেখে সঙ্গীদের দিকে তাক করুন।',
        'উঁচু স্থান ও রিলে নোড: দেয়াল ও ভেজা গাছে ওয়াইফাই/ব্লুটুথ সিগন্যাল কমে যায় — তাই ফোন ছাদ, বারান্দা বা উঁচু স্থানে রাখুন এবং মাঝপথে একটি ফোনে MeshChat Extender চালু রাখুন।',
        'নিরাপদ সোলার চার্জিং: সোলার প্যানেল সূর্যের দিকে কাত করে রাখুন, কিন্তু ফোন বা পাওয়ার ব্যাংক অবশ্যই প্যানেলের নিচে ছায়ায় রাখুন — কড়া রোদে ফোন গরম হলে ব্যাটারি ফুলে বা বন্ধ হয়ে যেতে পারে।',
        'ডায়নামো / মোটর দিয়ে জরুরি পাওয়ার: নষ্ট প্রিন্টার, ফ্যান বা ড্রিলের ৬–১২ ভোল্ট ডিসি মোটর হাতল দিয়ে ঘুরিয়ে ডায়োড ও 5V রেগুলেটর (বা পাওয়ার ব্যাংক বাফার) হয়ে চার্জ দিন; অনিয়ন্ত্রিত ভোল্টেজ সরাসরি ফোনে দেবেন না।',
      ],
      warningEn:
          'NEVER connect an unregulated spinning motor/dynamo directly into a phone USB port (voltage spikes fry charging ICs), and never leave phones charging in direct hot sunlight.',
      warningBn:
          'রেগুলেটর বা পাওয়ার ব্যাংক বাফার ছাড়া ডায়নামো/মোটরের সরাসরি তার ফোনে লাগাবেন না (ভোল্টেজ বেড়ে ফোনের চার্জিং আইসি পুড়ে যাবে) এবং রোদে ফোন গরম হতে দেবেন না।',
    ),
    _SurvivalTopic(
      id: 'diy_compass',
      titleEn: 'DIY Magnetic Compass from Scrap Electronics',
      titleBn: 'ভাঙা ইলেকট্রনিক্স থেকে হাতে তৈরি কম্পাস',
      urgencyBadge: 'SURVIVAL TOOLS',
      keywords: [
        _Kw('compass', 3),
        _Kw('diy', 3),
        _Kw('banano', 3),
        _Kw('banabo', 3),
        _Kw('needle', 3),
        _Kw('pin', 2),
        _Kw('sui', 3),
        _Kw('suye', 3),
        _Kw('magnet', 3),
        _Kw('chumbok', 3),
        _Kw('headphone', 3),
        _Kw('earphone', 3),
        _Kw('speaker', 3),
        _Kw('leaf', 2),
        _Kw('pata', 2),
        _Kw('float', 2),
        _Kw('কম্পাস', 3),
        _Kw('বানানো', 3),
        _Kw('সুই', 3),
        _Kw('চুম্বক', 3),
        _Kw('হেডফোন', 3),
      ],
      triggerPhrases: [
        'compass banano',
        'compass banabo',
        'diy compass',
        'make a compass',
        'make compass',
        'magnetic compass',
        'needle compass',
        'কম্পাস বানানো',
      ],
      stepsEn: [
        'Salvage a Strong Magnet: Open any broken headphone, earbud, small speaker, or phone vibration motor to extract the tiny strong neodymium magnet disc.',
        'Magnetize the Needle: Hold a steel sewing needle, safety pin, or straightened paperclip and stroke it 30–50 times in ONE direction ONLY (lift magnet up on the return stroke) from eye to tip.',
        'Float Without Friction: Pour still water into a cup, bowl, or cut bottle bottom sheltered from wind. Float a small dry leaf, bottle cork, or piece of plastic wrap on the surface.',
        'Read North-South: Place the magnetized needle horizontally on the floating leaf — it slowly rotates to align North-South. Cross-check which end is North once against the rising East / setting West sun!',
      ],
      stepsBn: [
        'চুম্বক সংগ্রহ: নষ্ট হেডফোন, ইয়ারফোন, ছোট স্পিকার বা পুরনো ডিস্ক ড্রাইভ খুলে ভেতরের শক্তিশালী নিওডিমিয়াম চুম্বকটি বের করুন।',
        'সুই চুম্বকায়ন: একটি সেলাইয়ের সুই বা সেফটি পিন নিয়ে চুম্বক দিয়ে একদিকেই (যেমন গোড়া থেকে আগার দিকে, ফিরিয়ে আনার সময় ওপরে তুলে) ৩০–৫০ বার ঘষুন।',
        'পানিতে ভাসানো: বাতাসমুক্ত স্থির স্থানে বাটিতে বা কাটা বোতলে পানি নিয়ে ওপরে একটি শুকনো পাতা, কর্ক বা পাতলা প্লাস্টিকের টুকরো ভাসিয়ে দিন।',
        'দিক নির্ণয়: চুম্বকায়িত সুইটি সাবধানে ভাসমান পাতার ওপর আড়াআড়ি রাখুন — এটি ধীরে ধীরে ঘুরে উত্তর-দক্ষিণ বরাবর স্থির হবে (সূর্যের উদয়-অস্ত দেখে উত্তর প্রান্তটি একবার নিশ্চিত করে নিন)।',
      ],
      warningEn:
          'Keep iron knives, steel belt buckles, phones, and magnets at least 50 cm away while reading your DIY compass so the needle is not pulled off-course.',
      warningBn:
          'সঠিক দিক পড়ার সময় লোহার ছুরি, চুম্বক বা ফোন কম্পাস থেকে অন্তত ৫০ সেমি দূরে রাখুন, নতুবা কাঁটা ভুল দিকে ঘুরবে।',
    ),
    _SurvivalTopic(
      id: 'diy_power_beacon',
      titleEn: 'Emergency LED Beacon & Saltwater Aluminum Cell',
      titleBn: 'জরুরি এলইডি সংকেত বাতি ও লবণ-পানির ব্যাটারি',
      urgencyBadge: 'SURVIVAL TOOLS',
      keywords: [
        _Kw('led', 3),
        _Kw('beacon', 3),
        _Kw('coin', 3),
        _Kw('cr2032', 3),
        _Kw('resistor', 3),
        _Kw('saltwater', 3),
        _Kw('salt', 2),
        _Kw('lobon', 3),
        _Kw('aluminum', 3),
        _Kw('aluminium', 3),
        _Kw('foil', 2),
        _Kw('copper', 3),
        _Kw('carbon', 3),
        _Kw('tama', 3),
        _Kw('cell', 3),
        _Kw('bati', 2),
        _Kw('এলইডি', 3),
        _Kw('বাতি', 2),
        _Kw('লবণ', 3),
        _Kw('তামা', 3),
        _Kw('অ্যালুমিনিয়াম', 3),
      ],
      triggerPhrases: [
        'led beacon',
        'saltwater battery',
        'saltwater cell',
        'aluminum cell',
        'lobon pani battery',
        'coin cell led',
        'লবণ পানির ব্যাটারি',
        'এলইডি বাতি',
      ],
      stepsEn: [
        'LED Night Beacon (Coin Cell / AA): Salvage a 2V–3V LED from broken toys/chargers (Long leg = `+` anode; short leg / flat rim = `-` cathode). Pinch directly onto a 3V CR2032 coin cell wrapped in tape for 40+ hours of night signaling, or use 2x AA cells (3V) in series with a 100–330 ohm resistor.',
        'Emergency Saltwater / Aluminum Cell: Dissolve 2 tablespoons salt into a cup of warm water. Wrap a damp salted paper towel around a strip of crumpled aluminum foil (`-` anode), then wrap activated charcoal/pencil graphite core or clean copper strip (`+` cathode) outside WITHOUT touching the aluminum!',
        'Boost Voltage to Light an LED: One saltwater-aluminum cell gives ~0.8–1.1V (too low for one LED alone). Build 3–4 cups/sandwiches and connect them in SERIES (Copper/Carbon of Cell 1 -> Aluminum of Cell 2) to reach ~3V and power a dim red/amber LED.',
        'Maintain Power: Refresh saltwater drops when paper dries and scrape white oxidation off the aluminum foil if current fades.',
      ],
      stepsBn: [
        'জরুরি এলইডি (LED) সংকেত বাতি: নষ্ট খেলনা বা চার্জার থেকে একটি ২–৩ ভোল্ট LED নিন (লম্বা পা = `+`, খাটো পা / চ্যাপ্টা দিক = `-`)। ৩ ভোল্ট CR2032 কয়েন সেলের দুই পাশে পা দুটি চেপে টেপ দিয়ে আটকে দিলে টানা ৪০+ ঘণ্টা সংকেত বাতি জ্বলবে (২টি AA ব্যাটারিতে সিরিজে ১০০–৩৩০ ওহম রোধক ব্যবহার করুন)।',
        'লবণ-পানি ও অ্যালুমিনিয়াম সেল: আধা গ্লাস পানিতে ২ চামচ লবণ গোলান। অ্যালুমিনিয়াম ফয়েলের (`-` অ্যানোড) ওপর লবণ-পানিতে ভেজা টিস্যু/কাপড় জড়িয়ে তার বাইরে পেন্সিলের কালো কার্বন শিস, কাঠকয়লা বা তামার তার/পাত (`+` ক্যাথোড) রাখুন — তবে ফয়েল ও তামা যেন সরাসরি একে অন্যকে স্পর্শ না করে!',
        'ভোল্টেজ বাড়িয়ে বাতি জ্বালানো: একটি লবণ-পানির সেলে প্রায় ০.৮–১.১ ভোল্ট পাওয়া যায়। তাই ৩–৪টি সেল সিরিজে (একটির তামা/কার্বন পরেরটির অ্যালুমিনিয়ামের সাথে) জুড়লে প্রায় ৩ ভোল্ট পাওয়া যাবে, যা লাল বা হলুদ ছোট LED জ্বালাতে পারবে।',
        'সচল রাখা: কাগজ শুকিয়ে গেলে কয়েক ফোঁটা লবণ-পানি দিন এবং ফয়েলে সাদা আস্তরণ জমলে ঘষে পরিষ্কার করুন।',
      ],
      warningEn:
          'Handle low-voltage DC cells only — NEVER connect salvaged LEDs to household AC mains or damaged lithium coin cells/packs, and dispose of corroded saltwater cells safely away from drinking water.',
      warningBn:
          'শুধু কম ভোল্টেজের ডিসি সেলে কাজ করুন — বাড়ির ২২০ ভোল্ট এসি লাইনে বা ক্ষতিগ্রস্ত লিথিয়াম সেলে হাত দেবেন না এবং লবণ-পানির রাসায়নিক খাবার পানি থেকে দূরে রাখুন।',
    ),
    _SurvivalTopic(
      id: 'field_repair',
      titleEn: 'Field Gear Repair, Wire Splicing & Bottle Filter',
      titleBn: 'যন্ত্রপাতি মেরামত, তার জোড়া দেওয়া ও বোতল ফিল্টার তৈরি',
      urgencyBadge: 'SURVIVAL ENGINEERING',
      keywords: [
        _Kw('gear', 3),
        _Kw('pole', 3),
        _Kw('splice', 3),
        _Kw('wire', 3),
        _Kw('cable', 2),
        _Kw('tape', 2),
        _Kw('filter', 2),
        _Kw('charcoal', 3),
        _Kw('sand', 2),
        _Kw('gravel', 2),
        _Kw('repair', 2),
        _Kw('tar', 2),
        _Kw('jora', 3),
        _Kw('khamba', 2),
        _Kw('lathi', 2),
        _Kw('মেরামত', 3),
        _Kw('তার', 2),
        _Kw('জোড়া', 3),
        _Kw('ফিল্টার', 2),
        _Kw('কয়লা', 3),
        _Kw('বালি', 2),
      ],
      triggerPhrases: [
        'field gear repair',
        'gear repair',
        'splice wire',
        'wire splice',
        'tar jora',
        'broken pole',
        'filter banano',
        'bottle water filter',
        'তার জোড়া',
        'ফিল্টার বানানো',
      ],
      stepsEn: [
        'Splinting Broken Poles / Tools: Align the snapped shaft cleanly, place 2–3 rigid side splints (hardwood sticks, cut soda-can tube, or metal tent stakes) extending 10 cm past both sides of the break, and lash tightly end-to-end with paracord, shoelaces, or braided wire.',
        'Splicing Torn DC Wires Without Electrical Tape: Strip ~1.5 cm of plastic from each end, twist bare copper wires tightly together inline (Western Union splice). CRITICAL: Stagger the (+) and (-) wire cuts by 3 cm so bare copper joints NEVER sit side-by-side.',
        'Improvised Wire Insulation: Wrap each bare splice tightly with dry plastic bag strips, wax/pine resin, folded dry leaf + cordage, or shrunk PET plastic bottle rings warmed gently over embers (never bare hands on hot plastic).',
        'Improvised Bottle Water Filter: Cut off bottom of a plastic bottle and invert it. Layer from narrow neck upward: clean cotton cloth plug -> crushed wood charcoal (5 cm) -> fine clean sand (5 cm) -> coarse sand/pebbles (5 cm) -> top cloth pre-filter. ALWAYS boil 1 minute or disinfect after filtering!',
      ],
      stepsBn: [
        'ভাঙা লাঠি বা তাঁবুর খুঁটি মেরামত: ভাঙা অংশ সোজা করে দুই পাশে ১০ সেমি বাড়তি রেখে ২–৩টি শক্ত কাঠি বা অ্যালুমিনিয়ামের পাত (স্প্লিন্ট) জুতার ফিতা, দড়ি বা তার দিয়ে শক্ত করে প্যাঁচিয়ে বাঁধুন।',
        'টেপ ছাড়া ছেঁড়া তার জোড়া দেওয়া: তারের দুই মাথা থেকে ১.৫ সেমি প্লাস্টিক সরিয়ে তামার সুতাগুলো সমান্তরালভাবে শক্ত করে পেঁচিয়ে নিন। অবশ্যই (+) ও (-) তারের জোড়া কমপক্ষে ৩ সেমি আগে-পিছে আলাদা জায়গায় রাখুন যেন পরস্পর স্পর্শ করে শর্ট-সার্কিট না হয়।',
        'বিকল্প ইনসুলেশন: প্রতিটি খোলা তামার জোড়া আলাদাভাবে শুকনো পলিথিনের টুকরো, মোম/গাছের আঠা বা কাপড়-সুতা দিয়ে মুড়িয়ে আটকে দিন।',
        'বোতলে পানি ফিল্টার তৈরি: প্লাস্টিকের বোতলের নিচ কেটে উল্টো করে বসান। নিচ থেকে ওপরে স্তর সাজান: পরিষ্কার সুতি কাপড় -> গুঁড়া কাঠকয়লা (৫ সেমি) -> মিহি পরিষ্কার বালি (৫ সেমি) -> নুড়ি পাথর (৫ সেমি) -> ওপরের ছাঁকনি কাপড়। ফিল্টার করা পানি পান করার আগে অবশ্যই ফুটিয়ে বা শোধন করে নেবেন!',
      ],
      warningEn:
          'Never splice live wires or household mains, and NEVER drink bottle-filtered water without boiling/bleach/SODIS — sand & charcoal clear mud and odor, NOT bacteria or viruses.',
      warningBn:
          'চলমান বিদ্যুৎ লাইনে হাত দেবেন না এবং বোতল-ফিল্টার করা পানি না ফুটিয়ে বা শোধন না করে পান করবেন না — বালি ও কয়লা শুধু ময়লা ও গন্ধ দূর করে, জীবাণু নয়।',
    ),
  ];

  static final RegExp _bnUnicodeRe = RegExp(r'[\u0980-\u09FF]');

  static String _normalizeBanglish(String input) {
    var s = input.toLowerCase().trim();
    if (s.isEmpty || _bnUnicodeRe.hasMatch(s)) return s;

    s = s
        .replaceAll('bh', 'v')
        .replaceAll('ph', 'f')
        .replaceAll('sh', 's')
        .replaceAll('kh', 'k')
        .replaceAll('gh', 'g')
        .replaceAll('dh', 'd')
        .replaceAll('th', 't')
        .replaceAll('jh', 'j')
        .replaceAll('ch', 'c')
        .replaceAll('ee', 'i')
        .replaceAll('oo', 'u')
        .replaceAll('ou', 'o')
        .replaceAll('au', 'o')
        .replaceAll('q', 'k')
        .replaceAll('w', 'v')
        .replaceAll('z', 'j')
        .replaceAll('y', 'i');

    // Collapse repeated adjacent letters (e.g. saap -> sap, haar -> har)
    final buf = StringBuffer();
    String? prev;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch != prev) {
        buf.write(ch);
        prev = ch;
      }
    }
    return buf.toString();
  }

  static List<String> _tokenize(String input) {
    return RegExp(r'[a-zA-Z0-9\u0980-\u09FF]+')
        .allMatches(input.toLowerCase())
        .map((m) => m.group(0)!)
        .where((t) => t.isNotEmpty)
        .toList();
  }

  static int _levenshteinBounded(String a, String b, int maxDist) {
    if (a == b) return 0;
    if ((a.length - b.length).abs() > maxDist) return maxDist + 1;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    var prev = List<int>.generate(b.length + 1, (j) => j);
    var curr = List<int>.filled(b.length + 1, 0);

    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      var rowMin = curr[0];
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        final val = math.min(del, math.min(ins, sub));
        curr[j] = val;
        if (val < rowMin) rowMin = val;
      }
      if (rowMin > maxDist) return maxDist + 1;
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }

  static bool _looksBengaliOrBanglish(String query, List<String> rawTokens) {
    if (_bnUnicodeRe.hasMatch(query)) return true;
    for (final t in rawTokens) {
      if (_banglishIndicators.contains(t)) return true;
      final normT = _normalizeBanglish(t);
      if (normT.length >= 4) {
        for (final ind in _banglishIndicators) {
          if (ind.length >= 4 &&
              _levenshteinBounded(normT, _normalizeBanglish(ind), 1) <= 1) {
            return true;
          }
        }
      }
    }
    return false;
  }

  static SurvivalAiAnswer answer(
    String query, {
    SurvivalLangPreference language = SurvivalLangPreference.auto,
  }) {
    final trimmed = query.trim();
    final lower = trimmed.toLowerCase();
    final rawTokens = _tokenize(trimmed);
    final normQuery = _normalizeBanglish(lower);
    final isBnUnicode = _bnUnicodeRe.hasMatch(trimmed);
    final isBanglishOrBn = _looksBengaliOrBanglish(trimmed, rawTokens);

    final showBnFirst = language == SurvivalLangPreference.bengali ||
        (language == SurvivalLangPreference.auto && isBanglishOrBn);

    final langHint = isBnUnicode
        ? 'বাংলা + English'
        : isBanglishOrBn
            ? 'Banglish -> বাংলা + English'
            : 'English + বাংলা';

    // Pre-normalize meaningful non-stopword query tokens
    final meaningfulTokens = <String>[];
    for (final t in rawTokens) {
      if (!_stopwords.contains(t)) {
        meaningfulTokens.add(t);
      }
    }
    final activeTokens =
        meaningfulTokens.isNotEmpty ? meaningfulTokens : rawTokens;
    final normTokens = activeTokens.map(_normalizeBanglish).toList();

    _SurvivalTopic? bestTopic;
    int bestScore = 0;

    if (lower.isNotEmpty) {
      for (final topic in _topics) {
        int score = 0;

        // Phrase boost for natural multi-word intents (English, Bengali & Banglish)
        for (final phrase in topic.triggerPhrases) {
          final normPhrase = _normalizeBanglish(phrase);
          if (lower.contains(phrase)) {
            score += 18;
          } else if (normPhrase.length >= 6 && normQuery.contains(normPhrase)) {
            score += 14;
          }
        }

        // Direct substring hits on raw/normalized full phrase
        for (final kw in topic.keywords) {
          final normKw = _normalizeBanglish(kw.term);
          if (lower.contains(kw.term)) {
            score += kw.weight * 4;
          } else if (normKw.length >= 4 && normQuery.contains(normKw)) {
            score += kw.weight * 3;
          }
        }

        // Token-level exact + prefix + Levenshtein fuzzy hits
        for (var i = 0; i < activeTokens.length; i++) {
          final rawTok = activeTokens[i];
          final normTok = normTokens[i];
          int bestTokenScore = 0;

          for (final kw in topic.keywords) {
            final rawKw = kw.term;
            final normKw = _normalizeBanglish(rawKw);

            if (rawTok == rawKw || normTok == normKw) {
              bestTokenScore = math.max(bestTokenScore, kw.weight * 5);
              continue;
            }

            if (normTok.length >= 3 &&
                normKw.length >= 3 &&
                (normTok.startsWith(normKw) || normKw.startsWith(normTok)) &&
                (normTok.length - normKw.length).abs() <= 2) {
              bestTokenScore = math.max(bestTokenScore, kw.weight * 3);
              continue;
            }

            final allowedDist = normKw.length >= 6
                ? 2
                : (normKw.length >= 4 ? 1 : 0);
            if (allowedDist > 0 && normTok.length >= 3) {
              final dist = _levenshteinBounded(normTok, normKw, allowedDist);
              if (dist <= allowedDist) {
                final fuzzyPts =
                    dist == 1 ? kw.weight * 3 : math.max(1, kw.weight * 2 - 1);
                bestTokenScore = math.max(bestTokenScore, fuzzyPts);
              }
            }
          }
          score += bestTokenScore;
        }

        if (lower.contains(topic.titleEn.toLowerCase())) {
          score += 6;
        }

        if (score > bestScore) {
          bestScore = score;
          bestTopic = topic;
        }
      }
    }

    if (bestTopic != null && bestScore > 0) {
      return SurvivalAiAnswer(
        topicId: bestTopic.id,
        titleEn: bestTopic.titleEn,
        titleBn: bestTopic.titleBn,
        stepsEn: bestTopic.stepsEn,
        stepsBn: bestTopic.stepsBn,
        warningEn: bestTopic.warningEn,
        warningBn: bestTopic.warningBn,
        urgencyBadge: bestTopic.urgencyBadge,
        showBengaliPrimary: showBnFirst,
        matchedLanguageHint: langHint,
      );
    }

    return SurvivalAiAnswer(
      topicId: 'general_triage',
      titleEn: 'Offline Emergency Triage Priority (S.T.O.P.)',
      titleBn: 'অফলাইন জরুরি অবস্থা ও টিকে থাকার অগ্রাধিকার (S.T.O.P.)',
      urgencyBadge: 'SURVIVAL GUIDE',
      showBengaliPrimary: showBnFirst,
      matchedLanguageHint: langHint,
      stepsEn: const [
        'S — Sit & assess immediate danger (collapse, floodwater, snake, fire, electric lines).',
        'T — Treat life-threatening issues first: Airway/CPR, heavy bleeding, burns, snake bite immobilization.',
        'O — Observe resources & shelter: secure dry insulation, clean/boiled water, and phone battery.',
        'P — Plan rescue signaling: send MeshChat SOS with GPS, or use Morse Torch (... --- ...) and Rescue Whistle.',
      ],
      stepsBn: const [
        '১. তাৎক্ষণিক বিপদ থেকে নিরাপদ দূরত্বে যান (আগুন, বন্যার স্রোত, ভাঙা দেয়াল বা বৈদ্যুতিক তার)।',
        '২. জীবনরক্ষাকারী চিকিৎসা আগে: শ্বাস-প্রশ্বাস (CPR), প্রবল রক্তপাত বন্ধ করা ও আক্রান্তকে গরম রাখা।',
        '৩. বিশুদ্ধ পানি, শুষ্ক আশ্রয় ও ফোনের ব্যাটারি সংরক্ষণ করুন।',
        '৪. উদ্ধার সংকেত: MeshChat SOS, মর্স কোড টর্চ (... --- ...) বা Rescue Whistle চালু করুন।',
      ],
      warningEn:
          'Try asking in English, বাংলা, or Banglish: "sapa katla ki korbo", "rokto bondho", "pani poriskar", "vumikompo", "har vanga", or "CPR".',
      warningBn:
          'বাংলা, ইংরেজি বা বাংলিশে লিখুন: "sapa katla ki korbo", "rokto bondho", "pani poriskar", "vumikompo", "সাপের কামড়", বা "রক্তপাত"।',
    );
  }
}
