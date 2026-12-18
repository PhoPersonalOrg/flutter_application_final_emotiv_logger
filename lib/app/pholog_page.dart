import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../pholog/eventboard_config.dart';
import '../pholog/pholog_controller.dart';
import '../pholog/pholog_messages.dart';
import 'providers.dart';

/// Text notes and the PhoLog EventBoard. Logging does not touch EEG drains.
class PhoLogPage extends ConsumerStatefulWidget {
  const PhoLogPage({super.key});

  @override
  ConsumerState<PhoLogPage> createState() => _PhoLogPageState();
}

class _PhoLogPageState extends ConsumerState<PhoLogPage> {
  final _noteController = TextEditingController();
  final _historyScroll = ScrollController();
  final _offsets = <String, TextEditingController>{};
  final _toggles = <String, bool>{};

  EventBoardConfig? _config;
  String? _configError;
  late final PhoLogController _log;

  @override
  void initState() {
    super.initState();
    _log = ref.read(acquisitionSessionProvider).pholog;
    _log.lines.addListener(_onLines);
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    try {
      final config = await EventBoardConfig.load();
      if (!mounted) return;
      setState(() {
        _config = config;
        for (final button in config.buttons) {
          _offsets.putIfAbsent(button.id, TextEditingController.new);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _configError = 'Event board unavailable: $e');
    }
  }

  void _onLines() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_historyScroll.hasClients) return;
      _historyScroll.animateTo(
        _historyScroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    _log.lines.removeListener(_onLines);
    _noteController.dispose();
    _historyScroll.dispose();
    for (final controller in _offsets.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _logNote() {
    final text = _noteController.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a message to log.')),
      );
      return;
    }
    _log.logText(text);
    _noteController.clear();
  }

  void _tapButton(EventBoardButton button) {
    final offset = _offsets[button.id]?.text ?? '';
    bool? toggleOn;
    if (button.toggleable) {
      final next = !(_toggles[button.id] ?? false);
      setState(() => _toggles[button.id] = next);
      toggleOn = next;
    }
    _log.logEvent(
      eventName: button.eventName,
      buttonText: button.text,
      offsetText: offset,
      toggleOn: toggleOn,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = _log.lines.value;
    return Scaffold(
      appBar: AppBar(title: Text(_config?.title ?? 'Log')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _noteController,
                    textInputAction: TextInputAction.send,
                    decoration: const InputDecoration(
                      hintText: 'Note',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _logNote(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _logNote, child: const Text('Log')),
              ],
            ),
          ),
          Expanded(child: _History(lines: lines, scroll: _historyScroll)),
          const Divider(height: 1),
          SizedBox(
            height: 248,
            child: _board(),
          ),
        ],
      ),
    );
  }

  Widget _board() {
    final config = _config;
    if (_configError != null) {
      return Center(child: Text(_configError!));
    }
    if (config == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var row = 1; row <= config.rowCount; row++)
            Expanded(
              child: Row(
                children: [
                  for (var col = 1; col <= config.columnCount; col++)
                    Expanded(child: _cell(config.buttonAt(row, col))),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _cell(EventBoardButton? button) {
    if (button == null) return const SizedBox.shrink();
    final on = _toggles[button.id] ?? false;
    final color = Color(button.colorValue);
    final label = button.toggleable
        ? '${on ? 'ON' : 'OFF'}  ${button.text}'
        : button.text;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Column(
        children: [
          Expanded(
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: color,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  side: on
                      ? const BorderSide(color: Color(0xFFFF4444), width: 3)
                      : BorderSide.none,
                  textStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: () => _tapButton(button),
                child: Text(label, textAlign: TextAlign.center),
              ),
            ),
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 28,
            child: TextField(
              controller: _offsets[button.id],
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11),
              decoration: const InputDecoration(
                hintText: '0s',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 6,
                ),
                border: OutlineInputBorder(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _History extends StatelessWidget {
  const _History({required this.lines, required this.scroll});

  final List<PhoLogLine> lines;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    if (lines.isEmpty) {
      return const Center(child: Text('No log entries yet.'));
    }
    return ListView.builder(
      controller: scroll,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: lines.length,
      itemBuilder: (context, index) {
        return Text(
          lines[index].display,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        );
      },
    );
  }
}
