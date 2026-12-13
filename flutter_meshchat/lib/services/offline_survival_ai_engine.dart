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
    'jalano',
    'jwalano',
    'dhorano',
    'dia',
    'diye',
    'banano',
    'banabo',
    'porle',
    'sui',
    'suye',
    'chumbok',
    'lobon',
    'tama',
    'jora',
    'bati',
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
        _Kw('jalano', 3),
        _Kw('jwalano', 3),
        _Kw('dhorano', 3),
        _Kw('deshlai', 3),
        _Kw('diashlai', 3),
        _Kw('tula', 2),
        _Kw('kagoj', 2),
        _Kw('আগুন', 2),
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
      titleEn: 'Wet Phone Recovery, USB 5V & Wi-Fi Reflector',
      titleBn: 'ভেজা ফোন উদ্ধার, জরুরি USB পাওয়ার ও ওয়াইফাই রেঞ্জ বৃদ্ধি',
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
        _Kw('radio', 2),
        _Kw('usb', 3),
        _Kw('5v', 3),
        _Kw('series', 3),
        _Kw('parallel', 3),
        _Kw('wifi', 3),
        _Kw('reflector', 3),
        _Kw('antenna', 3),
        _Kw('range', 2),
        _Kw('short', 2),
        _Kw('porle', 2),
        _Kw('bheja', 3),
        _Kw('veja', 3),
        _Kw('phone', 3),
        _Kw('ফোন', 3),
        _Kw('মোবাইল', 3),
        _Kw('ভেজা', 3),
        _Kw('ইলেকট্রনিক্স', 3),
        _Kw('পাওয়ার ব্যাংক', 3),
        _Kw('ওয়াইফাই', 3),
        _Kw('মেরামত', 2),
      ],
      triggerPhrases: [
        'phone panite porle',
        'panite porle ki korbo',
        'electronic repair',
        'electronics repair',
        'water damaged phone',
        'usb 5v',
        'wifi range',
        'foil reflector',
        'ফোন পানিতে পড়লে',
      ],
      stepsEn: [
        'Water-Damaged Phone / Radio Recovery: Hold Power to shut OFF IMMEDIATELY (do NOT test screen or plug in a charger!). Remove case, SIM/SD tray, and battery if removable; shake water gently out of ports and blot dry.',
        'Moisture Drying (Avoid Shorts): Place device upright in warm dry airflow (fan or shaded breeze) with silica gel packets for 24–48 hours. Rinse saltwater/muddy splashes lightly in clean distilled/rubbing alcohol ONLY if safe, never use high-heat hairdryers or rice starch dust inside ports.',
        'Emergency Power (Series/Parallel & 5V USB): Series (+ to -) adds voltage (4x 1.5V AA = 6V; 3x = 4.5V emergency phone trickle). Parallel (+ to +, - to -) adds capacity at the SAME voltage. On an old USB cable: RED = +5V, BLACK = GND (0V) — strip and tape off unused Green/White data wires.',
        'DIY Aluminum Foil Signal Reflector: Curve aluminum foil (or a split shiny soda can) into a smooth parabola 5–8 cm behind a phone, router, or handheld radio antenna aimed toward teammates to focus Wi-Fi/radio range directionally.',
      ],
      stepsBn: [
        'পানিতে পড়া ফোন/রেডিও উদ্ধার: সাথে সাথে সুইচ সম্পূর্ণ বন্ধ করুন (চালু আছে কি না পরীক্ষা করবেন না বা চার্জার লাগাবেন না!)। কভার, সিম ট্রে ও সম্ভব হলে ব্যাটারি খুলে পোর্ট নিচের দিকে ঝাঁকিয়ে পানি বের করুন এবং নরম কাপড়ে মুছে নিন।',
        'শর্ট সার্কিট এড়িয়ে শুকানো: চালের গুঁড়া পোর্টে ঢুকতে পারে ও গরম হেয়ারড্রায়ারে সার্কিট গলে যায় — তাই ছায়ায় পাখার বাতাসে বা সিলিকা জেল প্যাকেটের সাথে ২৪–৪৮ ঘণ্টা শুকাতে দিন।',
        'জরুরি পাওয়ার ও USB 5V: সিরিজে (+ থেকে -) ভোল্টেজ বাড়ে (যেমন ৩–৪টি AA ব্যাটারিতে ৪.৫–৬ ভোল্ট) এবং প্যারালালে (+/+ ও -/-) ক্ষমতা বাড়ে। পুরনো USB ক্যাবলের লাল তার = +5V এবং কালো তার = GND; সবুজ/সাদা ডেটা তার আলাদা মুড়িয়ে রাখুন।',
        'অ্যালুমিনিয়াম ফয়েল ওয়াইফাই/রেডিও রিফ্লেক্টর: শক্ত কার্ডবোর্ডে অ্যালুমিনিয়াম ফয়েল (বা কোকের ক্যান কেটে চকচকে অংশ) বাঁকা প্যারাবোলা আকারে অ্যান্টেনার ৫–৮ সেমি পেছনে রাখলে সংকেত নির্দিষ্ট দিকে অনেক দূরে পৌঁছায়।',
      ],
      warningEn:
          'LITHIUM & CIRCUIT CAUTION: NEVER charge or jump-start a swollen, hot, hissing, or internally wet Li-ion/Li-Po battery or power bank. Never mix old/new batteries in parallel, and verify RED (+5V) vs BLACK (GND) polarity before powering devices.',
      warningBn:
          'সতর্কতা: ফোলা, অতিরিক্ত গরম বা ভেজা লিথিয়াম ব্যাটারি/পাওয়ার ব্যাংকে কখনোই চার্জ দেবেন না। প্যারালালে পুরনো ও নতুন ব্যাটারি মেশাবেন না এবং সংযোগের আগে লাল (+5V) ও কালো (GND) তার যাচাই করুন।',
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
