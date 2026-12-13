import 'package:flutter/material.dart';

import '../../services/offline_survival_ai_engine.dart';

class _AiExchange {
  final String question;
  final SurvivalAiAnswer answer;
  const _AiExchange(this.question, this.answer);
}

class OfflineSurvivalAiCard extends StatefulWidget {
  const OfflineSurvivalAiCard({super.key});

  @override
  State<OfflineSurvivalAiCard> createState() => _OfflineSurvivalAiCardState();
}

class _OfflineSurvivalAiCardState extends State<OfflineSurvivalAiCard> {
  final TextEditingController _queryCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  SurvivalLangPreference _lang = SurvivalLangPreference.auto;
  final List<_AiExchange> _history = [];

  @override
  void initState() {
    super.initState();
    _history.add(
      _AiExchange(
        'Emergency Triage Guide',
        OfflineSurvivalAiEngine.answer('', language: _lang),
      ),
    );
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _ask(String rawQuery) {
    final clean = rawQuery.trim();
    if (clean.isEmpty) return;
    final ans = OfflineSurvivalAiEngine.answer(clean, language: _lang);
    setState(() {
      _history.insert(0, _AiExchange(clean, ans));
      _queryCtrl.clear();
    });
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      children: [
        Card(
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.medical_services_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Offline Rescue AI (Zero Internet)',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'First-aid, snake bite, CPR, water, flood/quake in EN & বাংলা',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SegmentedButton<SurvivalLangPreference>(
                  segments: const [
                    ButtonSegment(
                      value: SurvivalLangPreference.auto,
                      label: Text('Auto'),
                    ),
                    ButtonSegment(
                      value: SurvivalLangPreference.english,
                      label: Text('English'),
                    ),
                    ButtonSegment(
                      value: SurvivalLangPreference.bengali,
                      label: Text('বাংলা'),
                    ),
                  ],
                  selected: {_lang},
                  onSelectionChanged: (sel) {
                    setState(() {
                      _lang = sel.first;
                      if (_history.isNotEmpty) {
                        final first = _history.first;
                        _history[0] = _AiExchange(
                          first.question,
                          OfflineSurvivalAiEngine.answer(
                            first.question == 'Emergency Triage Guide'
                                ? ''
                                : first.question,
                            language: _lang,
                          ),
                        );
                      }
                    });
                  },
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: OfflineSurvivalAiEngine.quickPrompts.map((p) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          label: Text(
                            p['label']!,
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: () => _ask(p['query']!),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _queryCtrl,
                        onSubmitted: _ask,
                        decoration: const InputDecoration(
                          hintText:
                              'Banglish, বাংলা, or EN: "sapa katla ki korbo", "rokto bondho"...',
                          isDense: true,
                          prefixIcon: Icon(Icons.psychology_alt_outlined),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () => _ask(_queryCtrl.text),
                      icon: const Icon(Icons.search, size: 18),
                      label: const Text('Ask'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: _scrollCtrl,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 92),
            itemCount: _history.length,
            itemBuilder: (context, index) {
              final item = _history[index];
              final ans = item.answer;
              final primaryBn = _lang == SurvivalLangPreference.bengali ||
                  (_lang == SurvivalLangPreference.auto &&
                      ans.showBengaliPrimary);
              final primaryTitle = primaryBn ? ans.titleBn : ans.titleEn;
              final secondaryTitle = primaryBn ? ans.titleEn : ans.titleBn;
              final primarySteps = primaryBn ? ans.stepsBn : ans.stepsEn;
              final secondarySteps = primaryBn ? ans.stepsEn : ans.stepsBn;
              final primaryWarn = primaryBn ? ans.warningBn : ans.warningEn;
              final secondaryWarn = primaryBn ? ans.warningEn : ans.warningBn;

              return Card(
                margin: const EdgeInsets.symmetric(vertical: 6),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.errorContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              ans.urgencyBadge,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onErrorContainer,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              ans.matchedLanguageHint,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onPrimaryContainer,
                                fontWeight: FontWeight.w700,
                                fontSize: 10,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Q: ${item.question}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        primaryTitle,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        secondaryTitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      for (int i = 0; i < primarySteps.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${i + 1}. ',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Expanded(child: Text(primarySteps[i])),
                            ],
                          ),
                        ),
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer
                              .withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: theme.colorScheme.error,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                primaryWarn,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 20),
                      Text(
                        primaryBn
                            ? 'English Steps ($secondaryTitle)'
                            : 'বাংলায় ধাপসমূহ ($secondaryTitle)',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (int i = 0; i < secondarySteps.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${i + 1}. ',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  secondarySteps[i],
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        secondaryWarn,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
