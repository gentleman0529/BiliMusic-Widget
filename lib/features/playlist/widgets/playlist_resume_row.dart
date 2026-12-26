import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:bilimusic/shared/motion/bm_pressable.dart';
import 'package:bilimusic/shared/motion/motion_tokens.dart';
import 'package:bilimusic/shared/ui/tokens/bm_colors.dart';
import 'package:bilimusic/shared/ui/tokens/bm_tokens.dart';
import 'package:bilimusic/shared/ui/tokens/bm_typography.dart';
import 'package:bilimusic/shared/utils/formatters.dart';

/// 点左侧只定位，右侧才会接管播放。当前已经在听时只提供定位。
class PlaylistResumeRow extends StatelessWidget {
  const PlaylistResumeRow({
    super.key,
    required this.index,
    required this.title,
    required this.position,
    required this.isLandscape,
    required this.isPlaying,
    required this.onResume,
  });

  final int index;
  final String title;
  final Duration position;
  final bool isLandscape;
  final bool isPlaying;
  final VoidCallback onResume;

  void _locate(BuildContext context) {
    // 歌单头的高度会随方向、标签、描述变化。从本行底部开始量，
    // 长歌单中尚未构建的目标行也能直接定位。
    final box = context.findRenderObject() as RenderBox;
    final viewport = RenderAbstractViewport.of(box);
    final scroll = Scrollable.of(context).position;
    final header = viewport.getOffsetToReveal(box, 0).offset + box.size.height;
    final extent = isLandscape ? BmTokens.trackRowCompact : BmTokens.trackRow;
    final visible =
        scroll.viewportDimension - MediaQuery.paddingOf(context).bottom;
    final offset =
        header + BmTokens.rowCompact + (index + 0.5) * extent - visible / 2;
    final target = offset.clamp(scroll.minScrollExtent, scroll.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(target);
    } else {
      scroll.animateTo(
        target,
        duration: BmMotion.large,
        curve: BmMotion.standard,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.bmColors;
    final type = context.bmType;
    final label = isPlaying ? '正在播放' : '上次听到';
    final info = '$label · 第 ${index + 1} 首';
    return Padding(
      padding: EdgeInsets.only(
        left: isLandscape ? BmTokens.contentInset : BmTokens.pageInset,
        right: isLandscape ? BmTokens.contentInset : BmTokens.pageInset,
        bottom: BmTokens.s3,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.accentSoft,
          borderRadius: BmTokens.r12All,
        ),
        child: Row(
          children: [
            Expanded(
              child: Tooltip(
                message: '定位到第 ${index + 1} 首',
                child: BmPressable(
                  onTap: () => _locate(context),
                  semanticLabel: '定位到第 ${index + 1} 首，$title',
                  child: Padding(
                    padding: const EdgeInsets.all(BmTokens.s3),
                    child: Row(
                      children: [
                        Icon(
                          Icons.my_location_rounded,
                          color: colors.accentDeep,
                          size: BmTokens.icon,
                        ),
                        const SizedBox(width: BmTokens.s2),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                position > Duration.zero && !isPlaying
                                    ? '$info · ${formatDuration(position)}'
                                    : info,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type.micro.copyWith(
                                  color: colors.accentDeep,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type.label.copyWith(
                                  color: colors.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            BmPressable(
              onTap: isPlaying ? () => _locate(context) : onResume,
              semanticLabel: isPlaying ? '定位' : '继续播放',
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: BmTokens.s3,
                  vertical: BmTokens.s3,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isPlaying)
                      Icon(
                        Icons.play_arrow_rounded,
                        size: BmTokens.icon,
                        color: colors.accentDeep,
                      ),
                    Text(
                      isPlaying ? '定位' : '继续播放',
                      style: type.caption.copyWith(
                        color: colors.accentDeep,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
