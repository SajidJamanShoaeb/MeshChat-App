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
  });
}

class _SurvivalTopic {
  final String id;
  final String titleEn;
  final String titleBn;
  final String urgencyBadge;
  final List<String> keywords;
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
      'label': 'Snake Bite / সাপের কামড়',
      'query': 'Snake bite first aid emergency',
    },
    {
      'label': 'Bleeding / রক্তপাত',
      'query': 'How to stop severe bleeding',
    },
    {
      'label': 'Water / পানি বিশুদ্ধ',
      'query': 'How to purify water offline',
    },
    {
      'label': 'CPR & Drowning / সিপিআর',
      'query': 'Drowning and CPR rescue steps',
    },
    {
      'label': 'Fracture / হাড় ভাঙা',
      'query': 'Broken bone fracture splint',
    },
    {
      'label': 'Quake & Flood / ভূমিকম্প-বন্যা',
      'query': 'Earthquake flood cyclone safety',
    },
    {
      'label': 'Burns / আগুন-পোড়া',
      'query': 'Burn injury emergency first aid',
    },
    {
      'label': 'Shelter / আশ্রয়',
      'query': 'Emergency shelter and hypothermia',
    },
    {
      'label': 'Navigation / দিক নির্ণয়',
      'query': 'Find north direction without compass',
    },
    {
      'label': 'SOS Signal / উদ্ধার সংকেত',
      'query': 'SOS distress signal morse whistle',
    },
  ];

  static const List<_SurvivalTopic> _topics = [
    _SurvivalTopic(
      id: 'snake_bite',
      titleEn: 'Snake Bite Emergency First Aid',
      titleBn: 'সাপে কামড়ালে জরুরি প্রাথমিক চিকিৎসা',
      urgencyBadge: 'CRITICAL MEDICAL',
      keywords: [
        'snake',
        'bite',
        'venom',
        'cobra',
        'viper',
        'fang',
        'krait',
        'saap',
        'shap',
        'kamor',
        'সাপ',
        'সাপে',
        'কামড়',
        'বিষ',
      ],
      stepsEn: [
        'Move the victim gently away from the snake and keep them completely calm and still — movement spreads venom faster.',
        'Remove rings, watches, bracelets, and tight clothing near the bite before swelling starts.',
        'Immobilize the bitten limb with a loose splint below or at heart level; keep the patient lying flat on their left side if nauseated.',
        'Wash gently with clean water if available and remember the snake color/shape without trying to catch or kill it.',
        'Trigger MeshChat SOS immediately and evacuate directly to the nearest hospital with antivenom.',
      ],
      stepsBn: [
        'আক্রান্ত ব্যক্তিকে শান্ত রাখুন এবং একদম নড়াচড়া করতে দেবেন না — নড়াচড়ায় বিষ দ্রুত শরীরে ছড়ায়।',
        'ফোলা শুরু হওয়ার আগেই কামড়ের স্থানের আংটি, ঘড়ি, চুড়ি বা টাইট কাপড় খুলে ফেলুন।',
        'আক্রান্ত হাত বা পা হালকা কাঠ/কাপড় দিয়ে স্থির (splint) রাখুন এবং হৃদপিণ্ডের নিচে বা সমান উচ্চতায় রাখুন।',
        'সম্ভব হলে পরিষ্কার পানি দিয়ে আলতোভাবে ধুয়ে দিন এবং দ্রুত অ্যান্টিভেনমযুক্ত নিকটস্থ হাসপাতালে নিয়ে যান।',
      ],
      warningEn:
          'DO NOT cut the wound, suck out venom, tie a tight tourniquet, apply ice/herbs, or give alcohol/tea.',
      warningBn:
          'ক্ষতস্থান কাটবেন না, মুখ দিয়ে বিষ চুষবেন না, শক্ত বাঁধন দেবেন না এবং কোনো গাছপালা বা ঝাড়ফুঁকে সময় নষ্ট করবেন না।',
    ),
    _SurvivalTopic(
      id: 'bleeding',
      titleEn: 'Severe Bleeding & Wound Control',
      titleBn: 'তীব্র রক্তপাত বন্ধ ও ক্ষত পরিচর্যা',
      urgencyBadge: 'CRITICAL TRAUMA',
      keywords: [
        'bleed',
        'bleeding',
        'blood',
        'cut',
        'wound',
        'injury',
        'gash',
        'tourniquet',
        'bandage',
        'rokto',
        'kata',
        'রক্ত',
        'রক্তপাত',
        'কাটা',
        'ক্ষত',
      ],
      stepsEn: [
        'Apply firm, continuous direct pressure directly over the wound using clean cloth, gauze, or sterile dressing for 10+ minutes.',
        'If blood soaks through the cloth, DO NOT remove it — stack another clean pad firmly on top and keep pressing.',
        'Elevate an injured arm or leg above heart level unless a bone fracture is suspected.',
        'Only for life-threatening limb arterial bleeding that will not stop with direct pressure: tie a 5 cm wide bandage 5–8 cm above the wound (never on a joint) and write down the exact time.',
      ],
      stepsBn: [
        'পরিষ্কার কাপড় বা গজ দিয়ে ক্ষতস্থানের ওপর টানা ১০ মিনিটের বেশি শক্ত করে চেপে ধরে রাখুন।',
        'কাপড় রক্তে ভিজে গেলে সেটি খুলবেন না — তার ওপর আরেকটি পরিষ্কার কাপড় বসিয়ে চাপ অব্যাহত রাখুন।',
        'হাড় ভাঙার সন্দেহ না থাকলে আহত হাত বা পা হৃদপিণ্ডের চেয়ে উঁচুতে তুলে ধরুন।',
        'চাপ দিয়েও জীবনহানিকর রক্তপাত না থামলে ক্ষতের ৫-৮ সেমি ওপরে চওড়া কাপড় দিয়ে বাঁধন (tourniquet) দিন এবং বাঁধার সময় লিখে রাখুন।',
      ],
      warningEn:
          'DO NOT peek under the bandage repeatedly while clotting or use thin wire/rope as a tourniquet.',
      warningBn:
          'রক্ত জমাট বাঁধার সময় বারবার কাপড় তুলে দেখবেন না এবং সরু তার বা দড়ি দিয়ে কখনোই বাঁধবেন না।',
    ),
    _SurvivalTopic(
      id: 'cpr_drowning',
      titleEn: 'Drowning Rescue & Adult CPR',
      titleBn: 'পানিতে ডোবা ও অজ্ঞান রোগীর সিপিআর (CPR)',
      urgencyBadge: 'LIFE SAVING',
      keywords: [
        'cpr',
        'drown',
        'drowning',
        'breath',
        'breathing',
        'choke',
        'unconscious',
        'faint',
        'pulse',
        'heart',
        'dube',
        'shash',
        'ডুবে',
        'শ্বাস',
        'অজ্ঞান',
        'সিপিআর',
      ],
      stepsEn: [
        'Ensure scene safety first. Lay the person flat on a firm surface and tap shoulders loudly: "Are you OK?"',
        'Check breathing for no more than 10 seconds. Tilt head back slightly and lift the chin to open the airway.',
        'If not breathing normally: place heel of one hand at center of chest, interlock the other hand, and push hard and fast 5–6 cm deep at 100–120 compressions/minute.',
        'If trained and safe (especially in drowning): give 2 rescue breaths every 30 chest compressions; otherwise continue hands-only compressions without stopping until help or breathing returns.',
      ],
      stepsBn: [
        'প্রথমে নিরাপদ স্থানে এনে শক্ত সমতল জায়গায় চিত করে শুইয়ে দিন এবং কাঁধে টোকা দিয়ে সাড়া দেখুন।',
        'সর্বোচ্চ ১০ সেকেন্ড শ্বাস-প্রশ্বাস পরীক্ষা করুন; থুতনি হালকা ওপরের দিকে তুলে শ্বাসনালি খুলে দিন।',
        'স্বাভাবিক শ্বাস না থাকলে বুকের মাঝখানে দুই হাতের তালু রেখে মিনিটে ১০০-১২০ বার গতিতে ৫-৬ সেমি গভীর করে চাপ (chest compression) দিন।',
        'পানিতে ডোবার ক্ষেত্রে প্রতি ৩০টি চাপে ২টি শ্বাস (rescue breath) দিন, অথবা সাহায্য না আসা পর্যন্ত বিরামহীনভাবে বুকে চাপ চালিয়ে যান।',
      ],
      warningEn:
          'DO NOT waste time pressing the stomach to drain swallowed water from a drowning victim.',
      warningBn:
          'পানিতে ডোবা ব্যক্তির পেট চেপে পানি বের করার চেষ্টায় মূল্যবান সময় নষ্ট করবেন না — সাথে সাথে সিপিআর শুরু করুন।',
    ),
    _SurvivalTopic(
      id: 'water',
      titleEn: 'Safe Drinking Water Purification',
      titleBn: 'জরুরি অবস্থায় নিরাপদ পানি বিশুদ্ধকরণ',
      urgencyBadge: 'SURVIVAL ESSENTIAL',
      keywords: [
        'water',
        'purify',
        'boil',
        'filter',
        'drink',
        'thirst',
        'dehydration',
        'ors',
        'pani',
        'jol',
        'পানি',
        'জল',
        'বিশুদ্ধ',
        'ফোটানো',
        'পানীয়',
      ],
      stepsEn: [
        'Pre-filter muddy or flood water first by letting sediment settle, then pouring through clean folded cotton cloth or charcoal + sand layers.',
        'Boiling (Safest): Bring clear filtered water to a full rolling boil for at least 1 full minute (3 minutes above 2,000m elevation).',
        'Chlorine / Bleach Disinfection (Unscented household 5–6% sodium hypochlorite ONLY): add 2 drops per liter of clear water (4 drops if cloudy), stir, and wait 30 minutes before drinking.',
        'SODIS Solar Method: Fill clear PET plastic bottles with clear water and leave in direct sunlight for at least 6 hours (2 days if cloudy).',
      ],
      stepsBn: [
        'ঘোলা পানি প্রথমে পাত্রে রেখে ময়লা থিতিয়ে নিন এবং পরিষ্কার সুতি কাপড় দিয়ে ছেঁকে নিন।',
        'ফোটানো (সবচেয়ে নিরাপদ): পানি পূর্ণভাবে টগবগ করে ফুটে ওঠার পর অন্তত ১ মিনিট (পাহাড়ে ৩ মিনিট) ফুটিয়ে ঠান্ডা করে পান করুন।',
        'পানি বিশুদ্ধকরণ ট্যাবলেট বা ব্লিচিং: প্রতি লিটার পরিষ্কার পানিতে ২ ফোঁটা গন্ধহীন সাধারণ ব্লিচ (৫-৬%) মিশিয়ে ৩০ মিনিট অপেক্ষা করে পান করুন।',
        'আগুন না থাকলে স্বচ্ছ প্লাস্টিকের বোতলে পানি ভরে অন্তত ৬ ঘণ্টা কড়া রোদে (SODIS) রাখুন।',
      ],
      warningEn:
          'DO NOT drink floodwater directly, seawater, urine, or water purified with scented bleach.',
      warningBn:
          'বন্যার পানি না ফুটিয়ে বা শোধন না করে পান করবেন না এবং সুগন্ধিযুক্ত ব্লিচ ব্যবহার করবেন না।',
    ),
    _SurvivalTopic(
      id: 'fracture',
      titleEn: 'Broken Bone & Fracture Splinting',
      titleBn: 'হাড় ভাঙা বা মচকালে করণীয় (স্প্লিন্ট)',
      urgencyBadge: 'MEDICAL FIRST AID',
      keywords: [
        'fracture',
        'broken',
        'bone',
        'sprain',
        'splint',
        'leg',
        'arm',
        'neck',
        'spine',
        'har',
        'bhanga',
        'হাড়',
        'ভাঙা',
        'মচকানো',
      ],
      stepsEn: [
        'Keep the injured limb in the exact position you found it — immobilize both the joint above and the joint below the break.',
        'Pad rigid splints (wooden sticks, rolled magazines, cardboard, trekking poles) with cloth so skin does not bruise.',
        'Tie bandages snugly above and below the fracture — never directly over the broken spot.',
        'Check fingers or toes every 15 minutes for warmth, pink color, and sensation; loosen slightly if cold or numb.',
      ],
      stepsBn: [
        'ভাঙা হাত বা পা যে অবস্থায় আছে সেভাবেই স্থির রাখুন; ভাঙা অংশের উপরের ও নিচের গিঁট একসাথে স্থির (immobilize) করতে হবে।',
        'কাঠের টুকরা, শক্ত কার্ডবোর্ড বা বাঁশের কঞ্চিতে নরম কাপড় পেঁচিয়ে স্প্লিন্ট তৈরি করুন।',
        'ভাঙা স্থানের ঠিক ওপরে না বেঁধে ভাঙা জায়গার দুই পাশে হালকাভাবে কাপড় দিয়ে বেঁধে দিন।',
        'প্রতি ১৫ মিনিটে আঙুলগুলো ঠান্ডা বা নীল হয়ে যাচ্ছে কি না পরীক্ষা করুন — অবশ মনে হলে বাঁধন সামান্য ঢিলা করুন।',
      ],
      warningEn:
          'DO NOT push protruding bone ends back inside or move someone with suspected neck/spine injury unless immediate fire/collapse danger exists.',
      warningBn:
          'হাড় চামড়া ভেদ করে বেরিয়ে এলে তা ভেতরে ঢোকানোর চেষ্টা করবেন না; ঘাড় বা মেরুদণ্ডে আঘাত সন্দেহ হলে রোগীকে নাড়াবেন না।',
    ),
    _SurvivalTopic(
      id: 'burns',
      titleEn: 'Burns & Smoke Inhalation Aid',
      titleBn: 'আগুনে পোড়া ও ধোঁয়ায় শ্বাসকষ্টের প্রাথমিক চিকিৎসা',
      urgencyBadge: 'URGENT MEDICAL',
      keywords: [
        'burn',
        'fire',
        'scald',
        'blister',
        'flame',
        'smoke',
        'heat',
        'pora',
        'agun',
        'পোড়া',
        'আগুন',
        'ফোস্কা',
        'ধোঁয়া',
      ],
      stepsEn: [
        'Stop the burning immediately ("Stop, Drop, and Roll" if clothing is on fire) and move to fresh air away from smoke.',
        'Cool the burn gently under cool (not icy) clean running water for 15–20 minutes.',
        'Remove watches, belts, and jewelry gently before swelling — DO NOT peel clothing stuck to burned skin.',
        'Cover loosely with clean non-stick plastic wrap or sterile gauze and keep the victim warm against shock.',
      ],
      stepsBn: [
        'কাপড়ে আগুন লাগলে দৌড়াবেন না — মাটিতে গড়াগড়ি দিয়ে আগুন নেভান এবং ধোঁয়া থেকে দূরে খোলা বাতাসে যান।',
        'পোড়া স্থানে বরফ নয়, বরং সাধারণ ঠান্ডা/কলের পরিষ্কার পানি ১৫-২০ মিনিট ধরে আলতোভাবে ঢালুন।',
        'চামড়ার সাথে লেগে থাকা কাপড় টেনে তুলবেন না; শুধু খোলার মতো গয়না বা ঘড়ি খুলে ফেলুন।',
        'পরিষ্কার নন-স্টিক গজ বা পরিষ্কার পাতলা প্লাস্টিক শিটে আলতো করে ঢেকে দ্রুত চিকিৎসাকেন্দ্রে নিন।',
      ],
      warningEn:
          'DO NOT pop blisters or apply toothpaste, butter, oil, egg, turmeric, or ice onto burns.',
      warningBn:
          'ফোস্কা ফাটাবেন না এবং পোড়া জায়গায় টুথপেস্ট, তেল, মাখন, ডিম, হলুদ বা বরফ লাগাবেন না।',
    ),
    _SurvivalTopic(
      id: 'disaster',
      titleEn: 'Earthquake, Flood & Cyclone Protocol',
      titleBn: 'ভূমিকম্প, বন্যা ও ঘূর্ণিঝড় নিরাপত্তা নির্দেশিকা',
      urgencyBadge: 'DISASTER PROTOCOL',
      keywords: [
        'earthquake',
        'quake',
        'flood',
        'cyclone',
        'storm',
        'tsunami',
        'landslide',
        'collapse',
        'disaster',
        'bhumikompo',
        'bonna',
        'jhor',
        'ভূমিকম্প',
        'বন্যা',
        'ঘূর্ণিঝড়',
        'ঝড়',
        'দুর্যোগ',
      ],
      stepsEn: [
        'Earthquake Indoors: DROP onto hands & knees, COVER head/neck under a sturdy table away from glass/walls, and HOLD ON until shaking stops.',
        'After Quake: Expect strong aftershocks, shut off gas/electricity if smelling gas or sparks, use stairs (never elevators), and turn on MeshChat SOS if trapped.',
        'Flood / Cyclone: Move early to higher ground or concrete shelter; disconnect main power breaker if water enters; carry drinking water, powerbank, whistle & ID.',
        'Trapped Under Rubble: Cover mouth with cloth against dust, conserve phone battery, use MeshChat Rescue Whistle or tap rhythmically on pipes/walls instead of shouting continuously.',
      ],
      stepsBn: [
        'ভূমিকম্পের সময়: শক্ত টেবিল বা বিমের নিচে বসে মাথা ও ঘাড় ঢেকে ধরে রাখুন (Drop, Cover, Hold On); কাঁচ, আলমারি ও জানালা থেকে দূরে থাকুন।',
        'কম্পন থামার পর: গ্যাস/বিদ্যুতের মেইন সুইচ বন্ধ করে সিঁড়ি দিয়ে খোলা জায়গায় যান (লিফট ব্যবহার করবেন না)। আফটারশকের জন্য প্রস্তুত থাকুন।',
        'বন্যা ও ঘূর্ণিঝড়: নিরাপদ উঁচু আশ্রয়কেন্দ্রে যান, বন্যার পানিতে হাঁটবেন না (স্রোত ও বৈদ্যুতিক তারের ঝুঁকি), এবং জরুরি খাবার-পানি-টর্চ সাথে রাখুন।',
        'ধ্বংসস্তূপে আটকে পড়লে: নাক-মুখ কাপড়ে ঢেকে রাখুন, চিৎকার করে শক্তি ক্ষয় না করে পাইপ বা দেয়ালে ৩ বার করে টোকা দিন ও Rescue Whistle/SOS চালু করুন।',
      ],
      warningEn:
          'DO NOT drive or walk through moving floodwater (just 15 cm of fast water can knock an adult down) and DO NOT stand near downed power lines.',
      warningBn:
          'স্রোতযুক্ত বন্যার পানিতে হাঁটবেন না বা গাড়ি চালাবেন না এবং ছিঁড়ে পড়া বৈদ্যুতিক তারের কাছে যাবেন না।',
    ),
    _SurvivalTopic(
      id: 'shelter',
      titleEn: 'Emergency Shelter & Cold / Hypothermia',
      titleBn: 'জরুরি আশ্রয় তৈরি ও অতিরিক্ত ঠান্ডা/হাইপোথার্মিয়া প্রতিরোধ',
      urgencyBadge: 'SURVIVAL ESSENTIAL',
      keywords: [
        'shelter',
        'cold',
        'hypothermia',
        'wet',
        'rain',
        'warm',
        'night',
        'camp',
        'tent',
        'heatstroke',
        'ashroy',
        'sheet',
        'আশ্রয়',
        'শীত',
        'ঠান্ডা',
        'বৃষ্টি',
      ],
      stepsEn: [
        'Pick high, dry ground away from dry riverbeds (flash flood risk), dead overhanging trees (widowmakers), and landslide slopes.',
        'Ground insulation matters most: layer dry leaves, cardboard, pine needles, or sleeping mats at least 10 cm thick underneath you so cold earth does not drain body heat.',
        'Build a small wind-blocking lean-to or A-frame tarp angled away from prevailing wind; keep internal volume compact to trap body warmth.',
        'Hypothermia: Move out of wind, replace wet clothing with dry layers, cover head/neck, and warm the core gently with dry blankets and warm sweet drinks if awake.',
      ],
      stepsBn: [
        'শুকনো নদীখাত, ঝুলন্ত মরা ডাল বা ভূমিধসের ঢাল এড়িয়ে উঁচু ও শুষ্ক জায়গায় আশ্রয় নিন।',
        'মাটির ঠান্ডা থেকে বাঁচতে নিচে অন্তত ৪ ইঞ্চি পুরু শুকনো পাতা, কার্ডবোর্ড বা চট বিছিয়ে দিন — মাটি সবচেয়ে দ্রুত শরীরের তাপ শোষণ করে।',
        'বাতাস প্রতিরোধী ছোট ত্রিপল বা ডালপালা দিয়ে বাতাসের বিপরীত দিকে মুখ করে আশ্রয় তৈরি করুন।',
        'হাইপোথার্মিয়া হলে ভেজা কাপড় দ্রুত বদলে শুকনো কাপড় পরান, মাথা ও গলা ঢাকুন এবং রোগী সজাগ থাকলে উষ্ণ মিষ্টি পানীয় দিন।',
      ],
      warningEn:
          'DO NOT run fuel stoves/charcoal inside a closed tent or room (deadly Carbon Monoxide poisoning) and DO NOT rub frostbitten skin.',
      warningBn:
          'বদ্ধ ঘর বা তাঁবুর ভেতর কয়লা বা গ্যাসের চুলা জ্বালাবেন না (কার্বন মনোক্সাইড বিষক্রিয়া মারাত্মক প্রাণঘাতী হতে পারে)।',
    ),
    _SurvivalTopic(
      id: 'navigation',
      titleEn: 'Find Direction Without Compass or Internet',
      titleBn: 'কম্পাস ও ইন্টারনেট ছাড়া দিক নির্ণয়',
      urgencyBadge: 'FIELD NAVIGATION',
      keywords: [
        'navigate',
        'navigation',
        'compass',
        'north',
        'south',
        'east',
        'west',
        'direction',
        'lost',
        'sun',
        'star',
        'stars',
        'dik',
        'রাস্তা',
        'দিক',
        'কম্পাস',
        'হারিয়ে',
        'উত্তর',
      ],
      stepsEn: [
        'Shadow-Stick Method (Daytime): Push a straight 1m stick upright in flat ground, mark the tip of its shadow (West). Wait 15–20 minutes, mark the new shadow tip (East). The line connecting West→East runs West-East; facing East, North is on your left.',
        'Sun Arc Check: The sun rises roughly East and sets roughly West; in the Northern Hemisphere (including Bangladesh/South Asia) at solar noon, the sun sits toward the South.',
        'North Star at Night: Locate the Big Dipper (সপ্তর্ষিমণ্ডল) bowl; follow the two outer lip stars 5x their distance in a straight line to find Polaris (ধ্রুবতারা), which stays True North.',
        'Follow water or high ground when lost: streams usually lead down toward roads and settlements, and MeshChat Tactical Radar shows live teammates using your phone compass.',
      ],
      stepsBn: [
        'ছায়া-কাঠি পদ্ধতি (দিনে): সমতল মাটিতে একটি সোজা কাঠি পুঁতে ছায়ার আগায় চিহ্ন দিন (এটি পশ্চিম)। ২০ মিনিট পর নতুন ছায়ার আগায় চিহ্ন দিন (এটি পূর্ব)। পূর্ব দিকে মুখ করে দাঁড়ালে আপনার বাম হাত হবে উত্তর দিক।',
        'সূর্যের অবস্থান: সূর্য পূর্ব দিকে ওঠে ও পশ্চিমে অস্ত যায়; দুপুরবেলা সূর্য সামান্য দক্ষিণ দিকে হেলে থাকে।',
        'রাতের তারা দেখে (ধ্রুবতারা): আকাশে সপ্তর্ষিমণ্ডল (Big Dipper)-এর সামনের দুটি তারা বরাবর সোজা ৫ গুণ দূরে তাকালে উজ্জ্বল ধ্রুবতারা (Polaris) পাবেন — এটিই প্রকৃত উত্তর দিক।',
        'রাস্তা হারালে পানির প্রবাহের নিচের দিকে গেলে সাধারণত জনবসতি বা রাস্তা পাওয়া যায়; পাশাপাশি MeshChat-এর Tactical Radar চালু রাখুন।',
      ],
      warningEn:
          'Stay put if injured or in zero visibility; broadcast your GPS via MeshChat Radar rather than wandering blindly at night.',
      warningBn:
          'আহত অবস্থায় বা ঘন অন্ধকার/কুয়াশায় অজানা পথে না হেঁটে নিরাপদ স্থানে অবস্থান করুন এবং MeshChat রাডারে অবস্থান পাঠান।',
    ),
    _SurvivalTopic(
      id: 'signaling',
      titleEn: 'SOS Rescue Signaling (Morse & Whistle)',
      titleBn: 'উদ্ধার সংকেত ও মর্স কোড এসওএস (SOS)',
      urgencyBadge: 'RESCUE SIGNAL',
      keywords: [
        'sos',
        'signal',
        'morse',
        'whistle',
        'flashlight',
        'torch',
        'rescue',
        'helicopter',
        'help',
        'udhar',
        'সিগন্যাল',
        'উদ্ধার',
        'বাঁশি',
        'টর্চ',
        'এসওএস',
      ],
      stepsEn: [
        'Universal Rule of Three: 3 sharp whistle blasts, 3 fires in a triangle, or 3 flashlight flashes every minute means "Immediate Distress".',
        'International Morse SOS is 3 short dots, 3 long dashes, 3 short dots (... --- ...). Use the SOS Morse Torch Loop in MeshChat Survival Tools to signal rescuers automatically.',
        'Use the Acoustic Rescue Whistle (3.2–3.4 kHz): sound carries much farther than human shouts without exhausting your voice or oxygen.',
        'Daytime Visibility: create high-contrast shapes on open ground (rocks/cloth forming big X or SOS) and reflect sunlight with a mirror or phone screen.',
      ],
      stepsBn: [
        'আন্তর্জাতিক বিপদ সংকেত (Rule of Three): প্রতি মিনিটে পরপর ৩ বার বাঁশি বাজানো, ৩ বার টর্চ জ্বালানো বা খোলা মাঠে ত্রিভুজ আকারে ৩টি ধোঁয়া তৈরি করা।',
        'মর্স কোড SOS (... --- ...): ৩টি ছোট ফ্ল্যাশ, ৩টি দীর্ঘ ফ্ল্যাশ, ৩টি ছোট ফ্ল্যাশ। MeshChat-এর Survival Tools থেকে "SOS Morse Loop" চালু করলে ফোন নিজেই এই সংকেত পাঠাবে।',
        'উদ্ধার বাঁশি ব্যবহার: চিৎকার করলে গলা ভেঙে যায় ও শক্তি নষ্ট হয় — Rescue Whistle-এর তীক্ষ্ণ শব্দ অনেক দূর পর্যন্ত পৌঁছায়।',
        'দিনের বেলায় খোলা জায়গায় পাথর বা উজ্জ্বল কাপড় দিয়ে বড় অক্ষরে "SOS" বা "X" চিহ্ন তৈরি করুন।',
      ],
      warningEn:
          'Conserve flashlight and phone battery by toggling signals in intervals or turning off unused radios like GPS/radar if rescued is delayed.',
      warningBn:
          'ব্যাটারি বাঁচাতে দীর্ঘ সময় একা থাকলে অপ্রয়োজনীয় ফ্ল্যাশ বন্ধ রেখে নির্দিষ্ট বিরতিতে সংকেত দিন।',
    ),
  ];

  static bool _looksBengaliOrBanglish(String query) {
    if (RegExp(r'[\u0980-\u09FF]').hasMatch(query)) return true;
    const banglish = [
      'saap',
      'shap',
      'rokto',
      'pani',
      'agun',
      'pora',
      'har',
      'bhanga',
      'bonna',
      'bhumikompo',
      'jhor',
      'dube',
      'ashroy',
      'sheet',
      'udhar',
      'ki korbo',
      'kivabe',
    ];
    final lower = query.toLowerCase();
    for (final w in banglish) {
      if (lower.contains(w)) return true;
    }
    return false;
  }

  static SurvivalAiAnswer answer(
    String query, {
    SurvivalLangPreference language = SurvivalLangPreference.auto,
  }) {
    final trimmed = query.trim();
    final lower = trimmed.toLowerCase();
    final showBnFirst = language == SurvivalLangPreference.bengali ||
        (language == SurvivalLangPreference.auto &&
            _looksBengaliOrBanglish(trimmed));

    _SurvivalTopic? bestTopic;
    int bestScore = 0;

    if (lower.isNotEmpty) {
      for (final topic in _topics) {
        int score = 0;
        for (final kw in topic.keywords) {
          if (lower.contains(kw)) {
            score += kw.length >= 4 ? 3 : 2;
          }
        }
        if (lower.contains(topic.titleEn.toLowerCase())) {
          score += 5;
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
      );
    }

    return SurvivalAiAnswer(
      topicId: 'general_triage',
      titleEn: 'Offline Emergency Triage Priority (S.T.O.P.)',
      titleBn: 'অফলাইন জরুরি অবস্থা ও টিকে থাকার অগ্রাধিকার (S.T.O.P.)',
      urgencyBadge: 'SURVIVAL GUIDE',
      showBengaliPrimary: showBnFirst,
      stepsEn: const [
        'S — Sit & assess immediate danger (collapse, floodwater, snake, fire, downed power lines).',
        'T — Treat life-threatening injuries first: Airway/CPR, heavy bleeding control, shock warmth.',
        'O — Observe resources & shelter: secure dry insulation, clean/boiled water, and phone battery.',
        'P — Plan rescue signaling: send MeshChat SOS with GPS, or use Morse Torch (... --- ...) and Rescue Whistle. Tap any topic chip above for detailed medical or survival steps!',
      ],
      stepsBn: const [
        '১. তাৎক্ষণিক বিপদ থেকে নিরাপদ দূরত্বে যান (আগুন, বন্যার স্রোত, ভাঙা দেয়াল বা বৈদ্যুতিক তার)।',
        '২. জীবনরক্ষাকারী চিকিৎসা আগে: শ্বাস-প্রশ্বাস (CPR), প্রবল রক্তপাত বন্ধ করা ও আক্রান্তকে গরম রাখা।',
        '৩. বিশুদ্ধ পানি, শুষ্ক আশ্রয় ও ফোনের ব্যাটারি সংরক্ষণ করুন।',
        '৪. উদ্ধার সংকেত: MeshChat SOS, মর্স কোড টর্চ (... --- ...) বা Rescue Whistle চালু করুন। নির্দিষ্ট বিষয়ের জন্য উপরের বাটন বা প্রশ্ন লিখুন।',
      ],
      warningEn:
          'Try asking specific keywords like "snake bite", "bleeding", "purify water", "CPR", "fracture", "earthquake", or "সাপের কামড় / পানি / রক্তপাত".',
      warningBn:
          'সুনির্দিষ্ট সাহায্যের জন্য লিখুন: সাপের কামড়, রক্তপাত, পানি বিশুদ্ধ, সিপিআর, হাড় ভাঙা, ভূমিকম্প বা আগুন।',
    );
  }
}
