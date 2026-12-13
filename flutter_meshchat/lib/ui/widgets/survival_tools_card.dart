import 'dart:io';

import 'package:flutter/material.dart';

import '../../services/survival_tools_service.dart';

class SurvivalToolsCard extends StatefulWidget {
  final SurvivalToolsService service;

  const SurvivalToolsCard({
    super.key,
    required this.service,
  });

  @override
  State<SurvivalToolsCard> createState() => _SurvivalToolsCardState();
}

class _SurvivalToolsCardState extends State<SurvivalToolsCard> {
  final TextEditingController _customCtrl = TextEditingController(text: 'HELP');
  bool _loopCustom = false;

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  void _openFullScreenStrobe(BuildContext context) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (ctx) => AnimatedBuilder(
        animation: widget.service,
        builder: (ctx, _) {
          final lit = widget.service.screenFlashLit;
          return GestureDetector(
            onTap: () => Navigator.of(ctx).pop(),
            child: Scaffold(
              backgroundColor: lit ? Colors.white : Colors.black,
              body: SafeArea(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        lit ? Icons.flash_on : Icons.flash_off,
                        size: 56,
                        color: lit ? Colors.black : Colors.white54,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.service.activeMorsePattern,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: lit ? Colors.black : Colors.white70,
                        ),
                      ),
                      const SizedBox(height: 20),
                      FilledButton.tonal(
                        onPressed: () {
                          widget.service.stopMorse();
                          Navigator.of(ctx).pop();
                        },
                        child: const Text('Stop & Close Screen Flash'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final svc = widget.service;
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: svc,
      builder: (context, _) {
        final previewMorse =
            SurvivalToolsService.encodeToMorseString(_customCtrl.text);

        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 92),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.flashlight_on,
                          color: svc.isMorseRunning
                              ? Colors.amber.shade700
                              : theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Morse Code Flashlight & Screen Strobe',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (svc.isMorseRunning || svc.isWhistleRunning)
                          TextButton.icon(
                            onPressed: svc.stopAll,
                            icon: const Icon(Icons.stop_circle_outlined),
                            label: const Text('Stop All'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 50),
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: svc.screenFlashLit
                            ? Colors.white
                            : const Color(0xFF12181B),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: svc.screenFlashLit
                              ? Colors.amber
                              : theme.colorScheme.outlineVariant,
                          width: svc.screenFlashLit ? 2.5 : 1,
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            svc.isMorseRunning
                                ? 'TX: ${svc.activeText}'
                                : 'READY • SOS (... --- ...)',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: svc.screenFlashLit
                                  ? Colors.black
                                  : Colors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            svc.isMorseRunning
                                ? svc.activeMorsePattern
                                : '... --- ...',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 16,
                              letterSpacing: 1.5,
                              fontWeight: FontWeight.w700,
                              color: svc.screenFlashLit
                                  ? Colors.black87
                                  : const Color(0xFF69F0AE),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: svc.isMorseRunning && svc.isSosLoop
                                ? theme.colorScheme.error
                                : const Color(0xFFD84315),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: svc.toggleSosLoop,
                          icon: Icon(
                            svc.isMorseRunning && svc.isSosLoop
                                ? Icons.stop
                                : Icons.sos,
                          ),
                          label: Text(
                            svc.isMorseRunning && svc.isSosLoop
                                ? 'Stop SOS Morse Loop'
                                : 'Start SOS Morse Loop',
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {
                            if (!svc.isMorseRunning) {
                              svc.toggleSosLoop();
                            }
                            _openFullScreenStrobe(context);
                          },
                          icon: const Icon(Icons.brightness_high),
                          label: const Text('Full-Screen Strobe'),
                        ),
                      ],
                    ),
                    if (Platform.isAndroid) ...[
                      const SizedBox(height: 6),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Use Hardware Camera LED Torch'),
                        subtitle: const Text(
                          'Pulses rear camera flash together with screen strobe.',
                        ),
                        value: svc.useHardwareTorch,
                        onChanged: svc.setUseHardwareTorch,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          'Dot speed: ${svc.unitMs} ms',
                          style: theme.textTheme.bodySmall,
                        ),
                        Expanded(
                          child: Slider(
                            min: 100,
                            max: 300,
                            divisions: 8,
                            value: svc.unitMs.toDouble(),
                            onChanged: (v) => svc.setUnitMs(v.round()),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 18),
                    Text(
                      'Custom Text-to-Morse Transmitter',
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _customCtrl,
                      onChanged: (_) => setState(() {}),
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Message (e.g. HELP, WATER, MEDIC)',
                        prefixIcon: Icon(Icons.bolt),
                        isDense: true,
                      ),
                    ),
                    if (previewMorse.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Morse: $previewMorse',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Checkbox(
                          value: _loopCustom,
                          onChanged: (v) =>
                              setState(() => _loopCustom = v ?? false),
                        ),
                        const Text('Repeat loop'),
                        const Spacer(),
                        if (svc.isMorseRunning && !svc.isSosLoop)
                          OutlinedButton.icon(
                            onPressed: svc.stopMorse,
                            icon: const Icon(Icons.stop),
                            label: const Text('Stop'),
                          )
                        else
                          FilledButton.tonalIcon(
                            onPressed: _customCtrl.text.trim().isEmpty
                                ? null
                                : () => svc.transmitText(
                                      _customCtrl.text,
                                      loop: _loopCustom,
                                    ),
                            icon: const Icon(Icons.send),
                            label: const Text('Flash Morse'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.campaign,
                          color: svc.isWhistleRunning
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Acoustic Rescue Whistle (3.2–3.4 kHz)',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Emits sharp rhythmic rescue-whistle frequency bursts at alarm volume to help rescuers locate you without exhausting your voice.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: svc.isWhistleRunning
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: svc.toggleWhistle,
                        icon: Icon(
                          svc.isWhistleRunning
                              ? Icons.volume_off
                              : Icons.record_voice_over,
                        ),
                        label: Text(
                          svc.isWhistleRunning
                              ? 'STOP RESCUE WHISTLE'
                              : 'SOUND RESCUE WHISTLE',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    if (svc.statusMessage != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        svc.statusMessage!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
