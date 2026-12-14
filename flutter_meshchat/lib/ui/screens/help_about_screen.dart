import 'package:flutter/material.dart';

import '../../state/app_controller.dart';
import '../widgets/about_developer_card.dart';
import 'share_app_screen.dart';

class HelpAboutScreen extends StatefulWidget {
  final AppController controller;
  const HelpAboutScreen({super.key, required this.controller});

  @override
  State<HelpAboutScreen> createState() => _HelpAboutScreenState();
}

class _HelpAboutScreenState extends State<HelpAboutScreen> {
  bool _isBengali = false;
  int _expandVersion = 0;
  final Set<int> _expandedIndices = {0};

  void _toggleExpandAll(bool expand, int total) {
    setState(() {
      _expandedIndices.clear();
      if (expand) {
        for (var i = 0; i < total; i++) {
          _expandedIndices.add(i);
        }
      }
      _expandVersion++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final topics = _buildTopics(_isBengali);
    final allExpanded = _expandedIndices.length == topics.length;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isBengali ? 'সাহায্য, গাইড ও পরিচিতি' : 'Help, User Guide & About',
        ),
        actions: [
          IconButton(
            tooltip: _isBengali
                ? (allExpanded ? 'সব বন্ধ করুন' : 'সব খুলুন')
                : (allExpanded ? 'Collapse all' : 'Expand all'),
            icon: Icon(
              allExpanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
            ),
            onPressed: () => _toggleExpandAll(!allExpanded, topics.length),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AboutDeveloperCard(
                    controller: widget.controller,
                    isBengali: _isBengali,
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  Icons.wifi_tethering_rounded,
                                  color: scheme.primary,
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _isBengali
                                          ? 'ইন্টারনেট ছাড়াই অ্যাপ পাঠান (SHAREit Mode)'
                                          : 'Send MeshChat Offline (SHAREit Mode)',
                                      style: theme.textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _isBengali
                                          ? 'যাদের ফোনে MeshChat নেই তাদেরকে Wi-Fi QR কোড বা ক্লাসিক Bluetooth দিয়ে সরাসরি APK পাঠান।'
                                          : 'Beam MeshChat via local Wi-Fi Hotspot QR download or Classic Bluetooth to phones without the app.',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.icon(
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => ShareAppScreen(
                                      controller: widget.controller,
                                    ),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                              label: Text(
                                _isBengali
                                    ? 'Share App (SHAREit Mode)'
                                    : 'Share App (SHAREit Mode)',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.translate_rounded,
                                color: scheme.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _isBengali
                                    ? 'ভাষা পরিবর্তন করুন'
                                    : 'Guide Language',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment<bool>(
                                value: false,
                                label: Text('English'),
                                icon: Icon(Icons.language_rounded, size: 16),
                              ),
                              ButtonSegment<bool>(
                                value: true,
                                label: Text('বাংলা'),
                                icon: Icon(Icons.menu_book_rounded, size: 16),
                              ),
                            ],
                            selected: {_isBengali},
                            onSelectionChanged: (sel) {
                              setState(() => _isBengali = sel.first);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_stories_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _isBengali
                                ? 'ধাপে ধাপে ব্যবহার নির্দেশিকা (${topics.length}টি অধ্যায়)'
                                : 'Step-by-Step Field Manual (${topics.length} Guides)',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              _toggleExpandAll(!allExpanded, topics.length),
                          icon: Icon(
                            allExpanded
                                ? Icons.unfold_less_rounded
                                : Icons.unfold_more_rounded,
                            size: 16,
                          ),
                          label: Text(
                            _isBengali
                                ? (allExpanded ? 'সব গুটিয়ে নিন' : 'সব খুলুন')
                                : (allExpanded ? 'Collapse All' : 'Expand All'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < topics.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _GuideExpansionCard(
                        key: ValueKey('guide_${i}_$_expandVersion'),
                        topic: topics[i],
                        initiallyExpanded: _expandedIndices.contains(i),
                        isBengali: _isBengali,
                        onExpansionChanged: (open) {
                          if (open) {
                            _expandedIndices.add(i);
                          } else {
                            _expandedIndices.remove(i);
                          }
                        },
                      ),
                    ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(
                        alpha: 0.5,
                      ),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: scheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Column(
                      children: [
                        Text(
                          AboutDeveloperCard.appTitle,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _isBengali
                              ? 'নির্মাতা ও ডেভেলপার: ${AboutDeveloperCard.developerName}'
                              : 'Created & Developed by: ${AboutDeveloperCard.developerName}',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${AboutDeveloperCard.copyrightNotice} • v${AboutDeveloperCard.appVersion}',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<_GuideTopic> _buildTopics(bool bn) {
    if (bn) {
      return const [
        _GuideTopic(
          icon: Icons.wifi_tethering_rounded,
          accent: Color(0xFF0B6E5C),
          title: 'ফোন-টু-ফোন ও ফোন-টু-পিসি অফলাইন সংযোগ',
          subtitle: 'ইন্টারনেট বা সিম ছাড়াই Wi-Fi Direct, পিসি হটস্পট ও Auto-Reconnect',
          diagramNodes: [
            _DiagramNode(Icons.smartphone_rounded, 'ফোন A'),
            _DiagramNode(Icons.wifi_tethering_rounded, 'Wi-Fi Direct / হটস্পট'),
            _DiagramNode(Icons.computer_rounded, 'ফোন B / পিসি'),
          ],
          steps: [
            'দুইটি ডিভাইসেই Wi-Fi ও Bluetooth চালু রাখুন (ইন্টারনেট ডাটা বা রাউটার লাগবে না)।',
            'অ্যান্ড্রয়েড ফোন-টু-ফোন সংযোগে Mesh ট্যাব বা অ্যাপ বারের Wi-Fi Scan আইকনে ট্যাপ করলে কাছের ডিভাইস Wi-Fi Direct ও BLE-তে নিজেই যুক্ত হয়ে যাবে।',
            'Windows বা Linux পিসির সাথে ফোনে কথা বলতে: এক ডিভাইসে Hotspot চালু করুন অথবা পিসি/ফোনকে একই লোকাল Wi-Fi-এ রাখুন—mDNS ও Auto-Reconnect প্রোটোকল স্বয়ংক্রিয়ভাবে সংযোগ ধরে রাখবে।',
            '১টি হটস্পটে ৮–১২টির বেশি মানুষ হলে "Cluster Bridge / Multi-Cluster Relay" মোড ব্যবহার করে একাধিক হটস্পট ক্লাস্টারের মধ্যে সংযোগ বজায় রাখুন।',
          ],
          tip: 'অ্যান্ড্রয়েড সেটিংস > Diagnostics কার্ড থেকে Location/Nearby Wi-Fi পারমিশন এবং Battery Unrestricted চালু রাখলে স্ক্রিন বন্ধ থাকলেও সংযোগ বিচ্ছিন্ন হয় না।',
        ),
        _GuideTopic(
          icon: Icons.hub_rounded,
          accent: Color(0xFF1565C0),
          title: 'মাল্টি-হপ মেশ রিলে কীভাবে কাজ করে',
          subtitle: 'বন্ধু ১ → বন্ধু ২ → বন্ধু ৩ হয়ে দূরের মানুষের কাছে মেসেজ পৌঁছানো',
          diagramNodes: [
            _DiagramNode(Icons.person_rounded, 'বন্ধু ১'),
            _DiagramNode(Icons.sync_alt_rounded, 'বন্ধু ২ (রিলে)'),
            _DiagramNode(Icons.person_pin_circle_rounded, 'বন্ধু ৩'),
          ],
          steps: [
            'আপনার সরাসরি রেঞ্জ (সাধারণত ৩০–১০০ মিটার) ছাড়িয়ে যেতে চাইলে মাঝখানের বন্ধুর ফোনে Mesh Extender / Repeater Mode চালু রাখুন।',
            'প্রতিটি মেসেজ প্রাপকের পাবলিক কী দিয়ে এনক্রিপ্ট ও Ed25519 দিয়ে সাইন করা থাকে—তাই মাঝের রিলে ডিভাইস মেসেজ পড়তে পারে না।',
            'Settings > Max HopCount TTL থেকে ১ থেকে ৭ হপ পর্যন্ত দূরত্ব নিয়ন্ত্রণ করতে পারবেন (জরুরি SOS ও টেক্সট সব হপে অগ্রাধিকার পায়)।',
            'Mesh ট্যাব থেকে রিয়েল-টাইম নেটওয়ার্ক টপোলজি ও কোন ডিভাইস কয় হপ দূরে আছে তা দেখতে পারবেন।',
          ],
          tip: 'দুর্যোগ এলাকায় একটি ল্যাপটপ বা উইন্ডোজ/লিনাক্স পিসি উঁচু জায়গায় রেখে মেশ রিপিটার হিসেবে ব্যবহার করলে পুরো এলাকার রেঞ্জ কয়েকগুণ বেড়ে যায়।',
        ),
        _GuideTopic(
          icon: Icons.call_rounded,
          accent: Color(0xFF2E7D32),
          title: 'ভয়েস ও ভিডিও কল, ভয়েস নোট এবং গ্রুপ চ্যাট',
          subtitle: 'সম্পূর্ণ অফলাইনে এনক্রিপ্টেড অডিও-ভিডিও যোগাযোগ ও পোল',
          diagramNodes: [
            _DiagramNode(Icons.mic_rounded, 'ভয়েস / নোট'),
            _DiagramNode(Icons.videocam_rounded, 'ভিডিও কল'),
            _DiagramNode(Icons.groups_rounded, 'গ্রুপ চ্যাট'),
          ],
          steps: [
            'যেকোনো বন্ধুর চ্যাট স্ক্রিনের উপরের কল বা ভিডিও আইকনে ট্যাপ করে সরাসরি লোকাল Wi-Fi-এ ফ্রি ভয়েস বা ভিডিও কল শুরু করুন।',
            'চ্যাটের মাইক বাটন চেপে ধরে দ্রুত ভয়েস নোট পাঠান, অথবা অ্যাট্যাচমেন্ট থেকে ছবি, ভিডিও, ফাইল, লোকেশন ও গ্রুপ পোল (Poll) শেয়ার করুন।',
            'Chats ট্যাবের "Create Group" বাটনে চাপ দিয়ে উদ্ধারকারী দল বা বন্ধুদের নিয়ে অফলাইন গ্রুপ খুলুন; প্রতিটি নামের পাশে থাকা #XXXX ট্যাগ দেখে সঠিক ব্যক্তিকে চিনুন।',
            'চ্যাট মেসেজের বাইরের ⋮ মেনু বা লং-প্রেস করে রিঅ্যাক্ট, রিপ্লাই, এডিট, পিন, ফরওয়ার্ড বা অবাঞ্ছিত ইউজারকে Block করতে পারবেন।',
          ],
          tip: 'নিরাপদ যোগাযোগের জন্য গুরুত্বপূর্ণ মেসেজ পিন করে রাখুন যাতে গ্রুপের সবাই উপরেই দেখতে পায়।',
        ),
        _GuideTopic(
          icon: Icons.radar_rounded,
          accent: Color(0xFF00838F),
          title: 'অফলাইন ট্যাকটিক্যাল রাডার, জিপিএস কম্পাস ও ব্রেডক্রাম্ব ট্র্যাকার',
          subtitle: 'ম্যাপ ডাউনলোড না থাকলেও দিকনির্দেশ, দূরত্ব ও ফেরার পথ খুঁজে পাওয়া',
          diagramNodes: [
            _DiagramNode(Icons.explore_rounded, 'জিপিএস কম্পাস'),
            _DiagramNode(Icons.radar_rounded, 'রাডার রিং'),
            _DiagramNode(Icons.timeline_rounded, 'ব্রেডক্রাম্ব পথ'),
          ],
          steps: [
            'Radar ট্যাবে গেলে আপনার নিজের অবস্থান মাঝখানে রেখে আশেপাশের সতীর্থ ও SOS পিনের রিয়েল-টাইম দূরত্ব ও কোণ (Bearing) দেখতে পাবেন।',
            'কোনো অফলাইন ম্যাপ ফাইল ছাড়াই হার্ডওয়্যার GPS ও ম্যাগনেটিক কম্পাসের সাহায্যে বাংলা ও ইংরেজিতে ৮ দিক (উত্তর-পূর্ব, দক্ষিণ-পশ্চিম ইত্যাদি) নির্দেশনা পাওয়া যায়।',
            'জঙ্গল, পাহাড় বা ধ্বংসস্তূপে পথ না হারাতে "Breadcrumb Path Tracker" চালু রাখুন—এটি প্রতি ১০ সেকেন্ডে আপনার হাঁটার পথ এঁকে রাখে যাতে সহজে ফিরে আসতে পারেন।',
            'ডেস্কটপ পিসিতে বিল্ট-ইন জিপিএস না থাকলেও কাছের অ্যান্ড্রয়েড ফোন থেকে রিলে করা GPS ও সঠিক বিয়ারিং দেখতে পাবেন।',
          ],
          tip: 'সঠিক জিপিএস লক পেতে খোলা আকাশের নিচে ১৫–৩০ সেকেন্ড অপেক্ষা করুন এবং ফোনের লোকেশন মোড High Accuracy-তে রাখুন।',
        ),
        _GuideTopic(
          icon: Icons.sos_rounded,
          accent: Color(0xFFC62828),
          title: 'জরুরি SOS বিকন, মর্স ফ্ল্যাশলাইট, হুইসেল ও অফলাইন এআই',
          subtitle: 'বিপদে সঙ্কেত পাঠানো ও ইন্টারনেট ছাড়াই জরুরি চিকিৎসা/সারভাইভাল পরামর্শ',
          diagramNodes: [
            _DiagramNode(Icons.sos_rounded, 'SOS ৩ সেকেন্ড'),
            _DiagramNode(Icons.flashlight_on_rounded, 'মর্স লাইট'),
            _DiagramNode(Icons.psychology_rounded, 'অফলাইন AI'),
          ],
          steps: [
            'ভাসমান লাল SOS বৃত্তাকার বাটনটি ৩ সেকেন্ড চেপে ধরলে (অথবা ট্যাপ করে কনফার্ম করলে) আপনার GPS স্থানাঙ্ক ও ব্যাটারির তথ্যসহ সব মেশ হপে SOS সাইরেন ও অ্যালার্ট পৌঁছে যাবে।',
            'SOS বাটনটি আঙুল দিয়ে টেনে স্ক্রিনের যেকোনো প্রান্তে সরিয়ে রাখতে পারবেন যাতে টাইপ করতে অসুবিধা না হয়।',
            'Radar ট্যাবের "Morse & Whistle" বাটনে গিয়ে ফ্ল্যাশলাইট ও স্ক্রিন স্ট্রোব দিয়ে SOS (... --- ...) বা কাস্টম টেক্সট সিগন্যাল পাঠান এবং ৩.২–৩.৪ kHz হাই-পিচ উদ্ধার হুইসেল বাজান।',
            'Radar ট্যাবের Offline Survival AI-তে বাংলা, ইংরেজি বা Banglish ("sapa katla ki korbo", "agun jalano") লিখে সাপে কাটা, রক্তপাত, ভূমিকম্প ও ইলেকট্রনিক্স মেরামতের ধাপে ধাপে গাইড পান।',
          ],
          tip: 'বিপদের সময় ব্যাটারি বাঁচাতে Settings থেকে অপ্রয়োজনীয় ফিচার বন্ধ রেখে শুধু SOS, GPS ও Mesh Radio চালু রাখুন।',
        ),
        _GuideTopic(
          icon: Icons.qr_code_2_rounded,
          accent: Color(0xFF6A1B9A),
          title: 'অফলাইন অ্যাপ শেয়ারিং (APK) ও QR কোড পেয়ারিং',
          subtitle: 'ইন্টারনেট ছাড়াই অন্যের ফোনে MeshChat ইনস্টল ও নিরাপদ বন্ধু যুক্ত করা',
          diagramNodes: [
            _DiagramNode(Icons.ios_share_rounded, 'APK শেয়ার'),
            _DiagramNode(Icons.qr_code_scanner_rounded, 'QR স্ক্যান'),
            _DiagramNode(Icons.verified_user_rounded, 'Verified বন্ধু'),
          ],
          steps: [
            'যাদের ফোনে MeshChat ইনস্টল নেই ও ইন্টারনেট নেই, তাদেরকে অ্যাপ পাঠাতে "Share App (SHAREit Mode)" চাপুন—হটস্পট চালু করে স্টেপ ২-এর ডাউনলোড QR কোড স্ক্যান করলেই সরাসরি APK ডাউনলোড হবে।',
            'Wi-Fi না থাকলে একই স্ক্রিনের "Send via Classic Bluetooth" বাটন ব্যবহার করে পুরোনো ফোনেও APK পাঠাতে পারবেন।',
            'অ্যাপের উপরের QR আইকনে ট্যাপ করে নিজের ভেরিফাইড QR কোড দেখান অথবা বন্ধুর QR স্ক্যান করুন—এতে সবুজ "Verified" ব্যাজ যুক্ত হয়।',
            'ডেস্কটপ (Windows/Linux) পিসি থেকেও হটস্পট (10.42.0.1:8080) বা QR স্ক্যানের মাধ্যমে অফলাইনে অ্যান্ড্রয়েড ফোনে APK পাঠানো যায়।',
          ],
          tip: 'প্রথমবার অচেনা মানুষের ভিড়ে চ্যাট করার আগে QR স্ক্যান বা ৪-অক্ষরের #XXXX হেক্স ট্যাগ মিলিয়ে পরিচয় নিশ্চিত করুন।',
        ),
      ];
    }

    return const [
      _GuideTopic(
        icon: Icons.wifi_tethering_rounded,
        accent: Color(0xFF0B6E5C),
        title: 'Offline Phone-to-Phone & Phone-to-PC Connection',
        subtitle: 'Zero-internet Wi-Fi Direct, PC Hotspot & Auto-Reconnect mesh',
        diagramNodes: [
          _DiagramNode(Icons.smartphone_rounded, 'Phone A'),
          _DiagramNode(Icons.wifi_tethering_rounded, 'Wi-Fi Direct / Hotspot'),
          _DiagramNode(Icons.computer_rounded, 'Phone B / PC'),
        ],
        steps: [
          'Keep Wi-Fi and Bluetooth turned ON on all devices—no mobile data, SIM card, or internet router is required.',
          'Between Android phones, tap the Wi-Fi Scan icon in the top bar or Mesh tab to discover nearby peers over Wi-Fi Direct DNS-SD and BLE.',
          'To connect Android phones with Windows or Linux PCs, turn on a mobile/PC Hotspot (or connect to the same local router); mDNS and Auto-Reconnect link peers automatically.',
          'When more than 8–12 devices gather around one hotspot, MeshChat activates Cluster Bridge load-balancing to relay packets across neighboring clusters.',
        ],
        tip: 'Check the Diagnostics / Health Check card in Settings and grant Unrestricted Battery so Android keeps discovery active even with the screen locked.',
      ),
      _GuideTopic(
        icon: Icons.hub_rounded,
        accent: Color(0xFF1565C0),
        title: 'How Multi-Hop Mesh Relay Works',
        subtitle: 'Extending range from Friend 1 → Friend 2 → Friend 3 without internet',
        diagramNodes: [
          _DiagramNode(Icons.person_rounded, 'Friend 1'),
          _DiagramNode(Icons.sync_alt_rounded, 'Friend 2 (Relay)'),
          _DiagramNode(Icons.person_pin_circle_rounded, 'Friend 3'),
        ],
        steps: [
          'Enable "Mesh Extender / Repeater Mode" in Settings on intermediate devices so packets automatically hop past direct single-radio range.',
          'Every message is end-to-end encrypted for the recipient and signed with Ed25519, so relay phones cannot read or spoof relayed messages.',
          'Adjust "Max HopCount TTL" (1 to 7 hops) in Settings; lightweight CHAT, PRESENCE, and SOS_ALERT packets receive priority across all hops.',
          'Open the Mesh tab anytime to inspect live neighbor counts, hop topology, and cluster load health.',
        ],
        tip: 'Placing a Windows or Linux laptop elevated with Mesh Repeater enabled acts as a powerful base-station relay across large camps or buildings.',
      ),
      _GuideTopic(
        icon: Icons.call_rounded,
        accent: Color(0xFF2E7D32),
        title: 'Voice & Video Calls, Voice Notes & Group Chats',
        subtitle: 'Encrypted peer-to-peer calls, media sharing, reactions & polls',
        diagramNodes: [
          _DiagramNode(Icons.mic_rounded, 'Voice & Notes'),
          _DiagramNode(Icons.videocam_rounded, 'Video Calls'),
          _DiagramNode(Icons.groups_rounded, 'Group Mesh'),
        ],
        steps: [
          'Open any direct chat and tap the phone or video camera icon in the header to place an offline voice or video call over local Wi-Fi.',
          'Hold the microphone button to record instant voice notes, or use the attachment menu to share compressed photos, videos, documents, GPS pins, and polls.',
          'Tap "Create Group" on the Chats screen to coordinate rescue teams across Wi-Fi + BLE hops; use each member’s #XXXX hex tag to avoid name collisions.',
          'Tap the outside ⋮ action button next to any bubble (or long-press) to react with emojis, reply, edit, pin, forward, or block abusive peers.',
        ],
        tip: 'Pin critical rally-point updates in group chats so every team member sees them immediately at the top of the conversation.',
      ),
      _GuideTopic(
        icon: Icons.radar_rounded,
        accent: Color(0xFF00838F),
        title: 'Offline Tactical Radar, GPS Compass & Breadcrumb Tracker',
        subtitle: 'Navigate accurately with bearings & trails even with zero map tiles',
        diagramNodes: [
          _DiagramNode(Icons.explore_rounded, 'GPS Compass'),
          _DiagramNode(Icons.radar_rounded, 'Radar Rings'),
          _DiagramNode(Icons.timeline_rounded, 'Breadcrumbs'),
        ],
        steps: [
          'Open the Radar tab to view live distance rings, teammate positions, and incoming SOS distress pins relative to your current coordinates.',
          'Without downloading any offline map files, MeshChat calculates exact Haversine distance and 0°–360° forward bearing with 8-point Bengali & English directions.',
          'Turn ON "Breadcrumb Path Tracker" to record a point every 10 seconds along your walking route so you can backtrack safely in forests, fog, or rubble.',
          'Desktop PCs without built-in GPS hardware automatically display relayed coordinates from nearby paired phones.',
        ],
        tip: 'Step into an open sky area for 15–30 seconds when acquiring your first cold GPS lock for the sharpest compass bearing.',
      ),
      _GuideTopic(
        icon: Icons.sos_rounded,
        accent: Color(0xFFC62828),
        title: 'Emergency SOS Beacon, Morse Flashlight, Whistle & Survival AI',
        subtitle: 'Multi-hop distress alarms, rescue signals & offline emergency guidance',
        diagramNodes: [
          _DiagramNode(Icons.sos_rounded, 'Hold SOS 3s'),
          _DiagramNode(Icons.flashlight_on_rounded, 'Morse Strobe'),
          _DiagramNode(Icons.psychology_rounded, 'Survival AI'),
        ],
        steps: [
          'Hold the floating circular red SOS icon for 3 seconds (or tap to confirm) to broadcast an SOS Distress packet with GPS coordinates and battery percentage across all hops.',
          'Drag the circular SOS button anywhere along the screen edges so it never blocks your keyboard, messages, or send button.',
          'Open Radar > "Morse & Whistle" to flash international SOS (... --- ...) or custom text via camera torch/screen strobe, or sound the 3.2–3.4 kHz rescue whistle.',
          'Ask the built-in Offline Survival AI in English, Bengali, or Banglish (e.g., "snake bite", "agun jalano", "compass banano") for instant first-aid and field-engineering guides.',
        ],
        tip: 'In prolonged blackouts, keep SOS Beacon + Mesh Radio enabled while pausing heavy video transfers to stretch battery life.',
      ),
      _GuideTopic(
        icon: Icons.qr_code_2_rounded,
        accent: Color(0xFF6A1B9A),
        title: 'Sharing App Offline (APK) & QR Friend Pairing',
        subtitle: 'Distribute MeshChat with zero internet & verify friend keys locally',
        diagramNodes: [
          _DiagramNode(Icons.ios_share_rounded, 'APK Share'),
          _DiagramNode(Icons.qr_code_scanner_rounded, 'QR Scan'),
          _DiagramNode(Icons.verified_user_rounded, 'Verified Peer'),
        ],
        steps: [
          'To send MeshChat to phones without internet or Play Store, open "Share App (SHAREit Mode)" from Help or Settings—start your Wi-Fi Hotspot and have the receiver scan the Download QR Code with their phone camera to download MeshChat.apk at full Wi-Fi speed.',
          'Need to reach older phones without Wi-Fi? Tap "Send via Classic Bluetooth" inside Share MeshChat App to push the APK over Bluetooth OBEX.',
          'Tap the QR Scanner icon in the top bar (or "QR Add" in Chats) to show your identity QR code or scan a friend’s code face-to-face for a green "Verified" badge.',
          'On Windows or Linux desktops, Share App (SHAREit Mode) can also host a bundled or selected Android APK over your PC hotspot (e.g., 10.42.0.1:8080) with a scannable QR code.',
        ],
        tip: 'Always verify the 4-character #XXXX tag or scan QR codes in person when coordinating sensitive rescue operations in large crowds.',
      ),
    ];
  }
}

class _GuideTopic {
  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final List<_DiagramNode> diagramNodes;
  final List<String> steps;
  final String tip;

  const _GuideTopic({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.diagramNodes,
    required this.steps,
    required this.tip,
  });
}

class _DiagramNode {
  final IconData icon;
  final String label;
  const _DiagramNode(this.icon, this.label);
}

class _GuideExpansionCard extends StatelessWidget {
  final _GuideTopic topic;
  final bool initiallyExpanded;
  final bool isBengali;
  final ValueChanged<bool> onExpansionChanged;

  const _GuideExpansionCard({
    super.key,
    required this.topic,
    required this.initiallyExpanded,
    required this.isBengali,
    required this.onExpansionChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          onExpansionChanged: onExpansionChanged,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
          leading: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: topic.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(topic.icon, color: topic.accent, size: 22),
          ),
          title: Text(
            topic.title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              topic.subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              decoration: BoxDecoration(
                color: topic.accent.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: topic.accent.withValues(alpha: 0.25),
                ),
              ),
              child: Row(
                children: [
                  for (var i = 0; i < topic.diagramNodes.length; i++) ...[
                    Expanded(
                      child: _DiagramNodeChip(
                        node: topic.diagramNodes[i],
                        accent: topic.accent,
                      ),
                    ),
                    if (i < topic.diagramNodes.length - 1)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          size: 16,
                          color: topic.accent,
                        ),
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            for (var idx = 0; idx < topic.steps.length; idx++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: topic.accent.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${idx + 1}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: topic.accent,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          topic.steps[idx],
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.42,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.secondaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.lightbulb_outline_rounded,
                    size: 18,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${isBengali ? "টিপস: " : "Pro Tip: "}${topic.tip}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        height: 1.38,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiagramNodeChip extends StatelessWidget {
  final _DiagramNode node;
  final Color accent;

  const _DiagramNodeChip({
    required this.node,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: accent.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(node.icon, size: 20, color: accent),
          const SizedBox(height: 4),
          Text(
            node.label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 10.5,
            ),
          ),
        ],
      ),
    );
  }
}
