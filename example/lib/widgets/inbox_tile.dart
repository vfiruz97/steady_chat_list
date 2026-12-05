import 'package:flutter/material.dart';

import '../data/fake_inbox.dart';

/// One row of the inbox demos. The package draws nothing itself: this is
/// the app's widget.
class InboxTile extends StatelessWidget {
  const InboxTile({
    super.key,
    required this.chat,
    this.highlighted = false,
    this.onTap,
    this.onPin,
    this.onMute,
    this.onArchive,
  });

  final InboxChat chat;
  final bool highlighted;
  final VoidCallback? onTap;
  final VoidCallback? onPin;
  final VoidCallback? onMute;
  final VoidCallback? onArchive;

  static const _colors = [
    Color(0xFF3390EC),
    Color(0xFF43A047),
    Color(0xFFEF6C00),
    Color(0xFF8E24AA),
    Color(0xFFD81B60),
    Color(0xFF00897B),
  ];

  String get _clock {
    final time = DateTime.fromMillisecondsSinceEpoch(chat.time);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final number = int.tryParse(chat.id.substring(1)) ?? chat.id.hashCode;
    return Material(
      color: highlighted
          ? scheme.tertiaryContainer
          : chat.pin != null
              ? scheme.surfaceContainerHighest
              : scheme.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: _colors[number % _colors.length],
                foregroundColor: Colors.white,
                child: chat.group
                    ? const Icon(Icons.group, size: 22)
                    : Text(chat.title.substring(0, 1)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            chat.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (chat.muted)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Icon(
                              Icons.volume_off,
                              size: 14,
                              color: scheme.outline,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      chat.preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    _clock,
                    style: TextStyle(fontSize: 12, color: scheme.outline),
                  ),
                  const SizedBox(height: 4),
                  if (chat.unread > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: chat.muted ? scheme.outline : scheme.primary,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${chat.unread}',
                        style: TextStyle(fontSize: 12, color: scheme.onPrimary),
                      ),
                    )
                  else if (chat.pin != null)
                    Icon(Icons.push_pin, size: 16, color: scheme.outline)
                  else
                    const SizedBox(height: 16),
                ],
              ),
              if (onPin != null || onMute != null || onArchive != null)
                PopupMenuButton<VoidCallback>(
                  tooltip: 'Chat actions',
                  onSelected: (action) => action(),
                  itemBuilder: (context) => [
                    if (onPin != null)
                      PopupMenuItem(
                        value: onPin,
                        child: Text(chat.pin == null ? 'Pin' : 'Unpin'),
                      ),
                    if (onMute != null)
                      PopupMenuItem(
                        value: onMute,
                        child: Text(chat.muted ? 'Unmute' : 'Mute'),
                      ),
                    if (onArchive != null)
                      PopupMenuItem(
                        value: onArchive,
                        child: Text(chat.archived ? 'Unarchive' : 'Archive'),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
