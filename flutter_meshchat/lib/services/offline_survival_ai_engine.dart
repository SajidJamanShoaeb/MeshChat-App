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
      'query': 'agun pure gele burn first aid',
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
      'label': 'SOS Signal / উদ্ধার সংকেত',
      'query': 'sos morse whistle udhar signal',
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
    'ki',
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
    'doba',
    'panite',
    'shash',
    'nisshash',
    'oggyan',
    'behush',
    'ashroy',
    'asroy',
    'thanda',
    'sheet',
    'brishti',
    'dik',
    'rasta',
    'poth',
    'hariye',
    'harie',
    'udhar',
    'bansi',
    'bashi',
    'gorom',
    'bijli',
    'biddut',
    'bojropat',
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
        _Kw('doba', 3),
        _Kw('panite', 2),
        _Kw('breath', 3),
        _Kw('breathing', 3),
        _Kw('shash', 3),
        _Kw('nisshash', 3),
        _Kw('choke', 3),
        _Kw('unconscious', 3),
        _Kw('oggyan', 3),
        _Kw('oggan', 3),
        _Kw('behush', 3),
        _Kw('heart', 2),
        _Kw('pulse', 2),
        _Kw('ডুবে', 3),
        _Kw('ডোবা', 3),
        _Kw('শ্বাস', 3),
        _Kw('অজ্ঞান', 3),
        _Kw('বেহুঁশ', 3),
        _Kw('সিপিআর', 3),
      ],
      stepsEn: [
        'Move the person to firm flat ground, tap both shoulders, and shout loudly to check consciousness.',
        'Check breathing for max 10 seconds while tilting the head back slightly and lifting the chin.',
        'If not breathing normally: place heel of one hand on center of chest, interlock hands, and compress 5–6 cm deep at 100–120 compressions/min.',
        'For drowning victims, give 2 rescue breaths after every 30 chest compressions (or continue nonstop chest compressions until help arrives).',
      ],
      stepsBn: [
        'রোগীকে নিরাপদ শক্ত সমতল জায়গায় চিত করে শুইয়ে দিন এবং কাঁধে টোকা দিয়ে সাড়া পরীক্ষা করুন।',
        'সর্বোচ্চ ১০ সেকেন্ড শ্বাস দেখুন; মাথা হালকা পেছনে হেলিয়ে থুতনি তুলে শ্বাসনালি পরিষ্কার রাখুন।',
        'শ্বাস না চললে বুকের মাঝখানে দুই হাতের তালু রেখে মিনিটে ১০০–১২০ বার গতিতে ৫–৬ সেমি গভীর করে চাপ দিন।',
        'পানিতে ডোবার ক্ষেত্রে প্রতি ৩০টি চাপে ২টি মুখে শ্বাস (rescue breath) দিন অথবা সাহায্য না আসা পর্যন্ত বিরামহীনভাবে বুকে চাপ দিন।',
      ],
      warningEn:
          'DO NOT waste critical time pressing the stomach to squeeze water out of a drowning victim.',
      warningBn:
          'পানিতে ডোবা ব্যক্তির পেট চেপে পানি বের করার চেষ্টায় সময় নষ্ট করবেন না — সাথে সাথে সিপিআর শুরু করুন।',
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
        _Kw('fire', 3),
        _Kw('scald', 3),
        _Kw('blister', 3),
        _Kw('smoke', 2),
        _Kw('pora', 3),
        _Kw('poda', 3),
        _Kw('pure', 3),
        _Kw('pureche', 3),
        _Kw('agun', 3),
        _Kw('aagun', 3),
        _Kw('foska', 3),
        _Kw('foshka', 3),
        _Kw('dhowa', 2),
        _Kw('dhoya', 2),
        _Kw('পোড়া', 3),
        _Kw('পুড়ে', 3),
        _Kw('আগুন', 3),
        _Kw('ফোস্কা', 3),
        _Kw('ধোঁয়া', 2),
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
      titleEn: 'Earthquake, Flood & Cyclone Protocol',
      titleBn: 'ভূমিকম্প, বন্যা ও ঘূর্ণিঝড় নিরাপত্তা নির্দেশিকা',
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
        _Kw('দুর্যোগ', 2),
      ],
      stepsEn: [
        'Earthquake Indoors: DROP onto hands and knees, COVER head/neck under a strong table away from windows/shelves, HOLD ON until shaking stops.',
        'After Quake: Expect aftershocks, shut off gas/electricity if smelling gas, use stairs (never elevators), and trigger MeshChat SOS if trapped.',
        'Flood & Cyclone: Move early to elevated concrete shelters with clean water, ORS, powerbank, whistle & ID; disconnect main breaker if water enters.',
        'Trapped Under Debris: Cover nose/mouth with cloth, conserve voice, tap rhythmically 3 times on pipes/walls, and activate Rescue Whistle or SOS Torch.',
      ],
      stepsBn: [
        'ভূমিকম্পের সময়: শক্ত টেবিল বা বিমের নিচে বসে মাথা ও ঘাড় হাত দিয়ে ঢেকে রাখুন (Drop, Cover, Hold On); জানালা, কাঁচ ও আলমারি থেকে দূরে থাকুন।',
        'কম্পন থামার পর: গ্যাস/বিদ্যুতের মেইন সুইচ বন্ধ করে সিঁড়ি দিয়ে খোলা মাঠে যান (লিফট ব্যবহার করবেন না); আফটারশকের জন্য সতর্ক থাকুন।',
        'বন্যা ও ঘূর্ণিঝড়: দ্রুত উঁচু আশ্রয়কেন্দ্রে যান, বন্যার স্রোতে নামবেন না, ঘরে পানি ঢুকলে মেইন বিদ্যুৎ সংযোগ বিচ্ছিন্ন করুন।',
        'ধ্বংসস্তূপে আটকে পড়লে: নাক-মুখ কাপড়ে ঢাকুন, চিৎকার করে শক্তি ক্ষয় না করে পাইপ বা দেয়ালে ৩ বার করে টোকা দিন ও Rescue Whistle/SOS চালু করুন।',
      ],
      warningEn:
          'DO NOT walk or drive through fast-moving floodwater or approach fallen power lines.',
      warningBn:
          'স্রোতযুক্ত বন্যার পানিতে হাঁটবেন না বা গাড়ি চালাবেন না এবং ছিঁড়ে পড়া বৈদ্যুতিক তার থেকে দূরে থাকুন।',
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
      titleEn: 'Electric Shock & Lightning Safety',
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
        _Kw('thada', 2),
        _Kw('বিদ্যুৎ', 3),
        _Kw('কারেন্ট', 3),
        _Kw('বজ্রপাত', 3),
        _Kw('তার', 1),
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
      titleEn: 'Find Direction Without Compass or Internet',
      titleBn: 'কম্পাস ও ইন্টারনেট ছাড়া দিক নির্ণয়',
      urgencyBadge: 'FIELD NAVIGATION',
      keywords: [
        _Kw('navigate', 3),
        _Kw('navigation', 3),
        _Kw('compass', 3),
        _Kw('kompas', 3),
        _Kw('north', 2),
        _Kw('south', 2),
        _Kw('east', 2),
        _Kw('west', 2),
        _Kw('direction', 3),
        _Kw('lost', 3),
        _Kw('sun', 2),
        _Kw('star', 2),
        _Kw('stars', 2),
        _Kw('dik', 3),
        _Kw('rasta', 3),
        _Kw('poth', 3),
        _Kw('hariye', 3),
        _Kw('harie', 3),
        _Kw('uttor', 2),
        _Kw('রাস্তা', 3),
        _Kw('দিক', 3),
        _Kw('কম্পাস', 3),
        _Kw('হারিয়ে', 3),
        _Kw('উত্তর', 2),
      ],
      stepsEn: [
        'Shadow-Stick Method: Plant a straight 1m stick upright on level ground, mark the shadow tip (West). Wait 15–20 min and mark the new shadow tip (East). Facing East, North is to your left.',
        'Sun Arc: Sun rises roughly East and sets West; in Bangladesh/Northern Hemisphere at noon, the sun leans South.',
        'North Star at Night: Find the Big Dipper (সপ্তর্ষিমণ্ডল) outer two bowl stars and extend 5x straight out to locate Polaris (ধ্রুবতারা) = True North.',
        'When lost, downhill streams typically lead toward settlements/roads, and MeshChat Tactical Radar shows teammates offline.',
      ],
      stepsBn: [
        'ছায়া-কাঠি পদ্ধতি (দিনে): সমতল মাটিতে একটি সোজা কাঠি পুঁতে ছায়ার আগায় চিহ্ন দিন (পশ্চিম)। ২০ মিনিট পর নতুন ছায়ার আগায় চিহ্ন দিন (পূর্ব)। পূর্ব দিকে মুখ করলে বাম হাত উত্তর দিক।',
        'সূর্যের অবস্থান: সূর্য পূর্ব দিকে ওঠে ও পশ্চিমে অস্ত যায়; দুপুরবেলা সূর্য দক্ষিণ দিকে হেলে থাকে।',
        'রাতের তারা (ধ্রুবতারা): সপ্তর্ষিমণ্ডল (Big Dipper)-এর সামনের দুটি তারা বরাবর ৫ গুণ সোজা দূরে উজ্জ্বল ধ্রুবতারা পাবেন — এটিই উত্তর দিক।',
        'পথ হারালে ঝরনা বা খালের প্রবাহ ধরে নিচের দিকে নামলে সাধারণত জনবসতি বা রাস্তা পাওয়া যায়।',
      ],
      warningEn:
          'Stay put if injured or in fog/night; send coordinates over MeshChat Radar instead of wandering into hazards.',
      warningBn:
          'আহত অবস্থায় বা অন্ধকার/কুয়াশায় ঝুঁকিপূর্ণ পথে না হেঁটে নিরাপদ জায়গায় অবস্থান করুন ও MeshChat রাডারে অবস্থান পাঠান।',
    ),
    _SurvivalTopic(
      id: 'signaling',
      titleEn: 'SOS Rescue Signaling (Morse & Whistle)',
      titleBn: 'উদ্ধার সংকেত ও মর্স কোড এসওএস (SOS)',
      urgencyBadge: 'RESCUE SIGNAL',
      keywords: [
        _Kw('sos', 3),
        _Kw('signal', 3),
        _Kw('singal', 3),
        _Kw('morse', 3),
        _Kw('whistle', 3),
        _Kw('bansi', 3),
        _Kw('bashi', 3),
        _Kw('flashlight', 3),
        _Kw('torch', 3),
        _Kw('flash', 2),
        _Kw('rescue', 3),
        _Kw('udhar', 3),
        _Kw('bachao', 3),
        _Kw('alo', 2),
        _Kw('bipad', 2),
        _Kw('bipod', 2),
        _Kw('সিগন্যাল', 3),
        _Kw('উদ্ধার', 3),
        _Kw('বাঁশি', 3),
        _Kw('টর্চ', 3),
        _Kw('এসওএস', 3),
        _Kw('বাঁচাও', 3),
      ],
      stepsEn: [
        'International Distress Rule of Three: 3 whistle blasts, 3 light flashes, or 3 signal fires every minute.',
        'Morse Code SOS is 3 short, 3 long, 3 short flashes (... --- ...). Start "SOS Morse Loop" inside MeshChat Survival Tools to signal automatically.',
        'Use the Acoustic Rescue Whistle (3.2–3.4 kHz): high-pitched bursts travel far over rubble and wind while saving your voice.',
        'Daytime Air Rescue: Spell large high-contrast "SOS" or "X" on open ground using bright cloth/rocks and reflect sunlight with a mirror.',
      ],
      stepsBn: [
        'আন্তর্জাতিক বিপদ সংকেত (Rule of Three): প্রতি মিনিটে পরপর ৩ বার বাঁশি বাজানো, ৩ বার টর্চ জ্বালানো বা ৩টি সংকেত আগুন/ধোঁয়া তৈরি করা।',
        'মর্স কোড SOS (... --- ...): ৩টি ছোট ফ্ল্যাশ, ৩টি দীর্ঘ ফ্ল্যাশ, ৩টি ছোট ফ্ল্যাশ। MeshChat-এর "Morse & Whistle" ট্যাব থেকে স্বয়ংক্রিয়ভাবে এটি চালু করা যায়।',
        'উদ্ধার বাঁশি ব্যবহার: চিৎকারের চেয়ে ৩.২–৩.৪ kHz তীক্ষ্ণ বাঁশির শব্দ ধ্বংসস্তূপ ও বাতাসের ভেতর দিয়ে অনেক দূর পৌঁছায়।',
        'দিনের বেলায় খোলা মাঠে পাথর বা উজ্জ্বল কাপড় দিয়ে বড় অক্ষরে "SOS" বা "X" তৈরি করুন ও আয়না/ফোন দিয়ে রোদ প্রতিফলিত করুন।',
      ],
      warningEn:
          'Save phone battery by disabling GPS/radar toggles when conserving power between signal intervals.',
      warningBn:
          'ব্যাটারি বাঁচাতে দীর্ঘ অপেক্ষার সময় মাঝে মাঝে অপ্রয়োজনীয় ফ্ল্যাশ বন্ধ রেখে নির্দিষ্ট বিরতিতে সংকেত দিন।',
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
