import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:super_context_menu/super_context_menu.dart';

import 'package:bilimusic/shared/theme/app_palette.dart';
import 'package:bilimusic/shared/theme/app_tokens.dart';

class _EmptyListenable implements Listenable {
  const _EmptyListenable();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// 通用右键 / 长按上下文菜单容器。
///
/// - 桌面端（鼠标右键）：沿用 [ContextMenuWidget] 的桌面右键浮层菜单。
/// - 移动端（触屏长按）：不再使用 `super_context_menu` 自带的截图放大浮层
///   （会导致原行与放大截图、白底预览图三层重叠，且随手指微移颤动），
///   改为原位稳定长按 + 轻触觉震动 + 全屏毛玻璃背景遮罩 + 半透明毛玻璃底部操作面板。
class SpotlightMenu extends StatefulWidget {
  final MenuProvider menuProvider;
  final Widget child;

  const SpotlightMenu({
    super.key,
    required this.menuProvider,
    required this.child,
  });

  @override
  State<SpotlightMenu> createState() => _SpotlightMenuState();
}

class _SpotlightMenuState extends State<SpotlightMenu> {
  final GlobalKey _itemKey = GlobalKey();
  Offset _lastTouchGlobalPosition = Offset.zero;

  Future<void> _handleMobileLongPress() async {
    final request = MenuRequest(
      onShowMenu: const _EmptyListenable(),
      onHideMenu: ValueNotifier<MenuResult?>(null),
      onPreviewAction: const _EmptyListenable(),
      location: _lastTouchGlobalPosition,
    );
    final menu = await Future.value(widget.menuProvider(request));
    if (menu == null || !mounted) return;

    Rect? spotlightRect;
    try {
      final box = _itemKey.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        final topLeft = box.localToGlobal(Offset.zero);
        spotlightRect = topLeft & box.size;
      }
    } catch (_) {
      spotlightRect = null;
    }
    if (!mounted) return;

    HapticFeedback.mediumImpact();
    await _showMenuSheet(context, menu, spotlightRect: spotlightRect);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      key: _itemKey,
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (event.kind == PointerDeviceKind.touch ||
            event.kind == PointerDeviceKind.stylus) {
          _lastTouchGlobalPosition = event.position;
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: _handleMobileLongPress,
        child: widget.child,
      ),
    );
  }
}

/// 在全屏遮罩上将被长按条目的矩形区域挖空，使周围毛玻璃模糊而该条目原位保持原生清晰。
class _SpotlightHoleClipper extends CustomClipper<Path> {
  final Rect? holeRect;

  const _SpotlightHoleClipper(this.holeRect);

  @override
  Path getClip(Size size) {
    final path = Path()..addRect(Offset.zero & size);
    final hole = holeRect;
    if (hole != null && !hole.isEmpty) {
      path.addRect(hole);
      path.fillType = PathFillType.evenOdd;
    }
    return path;
  }

  @override
  bool shouldReclip(covariant _SpotlightHoleClipper oldClipper) {
    return oldClipper.holeRect != holeRect;
  }
}

Future<void> _showMenuSheet(
  BuildContext context,
  Menu menu, {
  Rect? spotlightRect,
}) {
  final scheme = Theme.of(context).colorScheme;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: _MenuSheet(menu: menu),
      );
    },
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeOutCubic,
      );
      final blurSigma = 10.0 * curved.value;

      return Stack(
        fit: StackFit.expand,
        children: [
          // 1. 挖空被长按条目的毛玻璃全屏背景遮罩：
          //    周围其他区域平滑模糊变暗，被长按的歌单/歌曲直接原位透出，无截图、无缩放、无四角白框、零延迟复原。
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(dialogContext).maybePop(),
            child: ClipPath(
              clipper: _SpotlightHoleClipper(spotlightRect),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(
                  sigmaX: blurSigma,
                  sigmaY: blurSigma,
                ),
                child: Container(
                  color: Colors.black.withValues(alpha: 0.26 * curved.value),
                ),
              ),
            ),
          ),
          // 2. 被长按条目区域的极柔和微光聚焦提示（无圆角切割、无白底框）
          if (spotlightRect != null)
            Positioned.fromRect(
              rect: spotlightRect,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(
                      alpha: 0.06 * curved.value,
                    ),
                    border: Border.symmetric(
                      horizontal: BorderSide(
                        color: scheme.primary.withValues(
                          alpha: 0.22 * curved.value,
                        ),
                        width: 0.8,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // 3. 底部毛玻璃菜单面板滑入
          Align(
            alignment: Alignment.bottomCenter,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: FadeTransition(opacity: curved, child: child),
            ),
          ),
        ],
      );
    },
  );
}

class _MenuSheet extends StatefulWidget {
  final Menu menu;

  const _MenuSheet({required this.menu});

  @override
  State<_MenuSheet> createState() => _MenuSheetState();
}

class _MenuSheetState extends State<_MenuSheet> {
  late final List<Menu> _stack = [widget.menu];

  void _back() {
    if (_stack.length > 1) {
      setState(() => _stack.removeLast());
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = context.appPalette;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppTokens.radiusLg),
          ),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(
              sigmaX: AppTokens.glassBlurSigma,
              sigmaY: AppTokens.glassBlurSigma,
            ),
            child: Material(
              color: palette.surfaceOverlay.withValues(alpha: 0.88),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(AppTokens.radiusLg),
                ),
                side: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.4),
                  width: 0.5,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildHandle(scheme),
                  if (_stack.length > 1) _buildSubmenuHeader(context),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(top: 4, bottom: 8),
                      children: [
                        for (final element in _stack.last.children)
                          ..._buildElement(context, element),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHandle(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }

  Widget _buildSubmenuHeader(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          IconButton(
            onPressed: _back,
            icon: const Icon(Icons.chevron_left),
            tooltip: '返回',
          ),
          Expanded(
            child: Text(
              _stack.last.title ?? '更多',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
            tooltip: '关闭',
          ),
        ],
      ),
    );
  }

  Iterable<Widget> _buildElement(
    BuildContext context,
    MenuElement element,
  ) sync* {
    final scheme = Theme.of(context).colorScheme;

    if (element is MenuSeparator) {
      yield Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Divider(height: 1, color: scheme.outlineVariant),
      );
      return;
    }

    if (element is MenuAction) {
      final disabled = element.attributes.disabled;
      final destructive = element.attributes.destructive;
      final textColor = disabled
          ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
          : destructive
          ? scheme.error
          : scheme.onSurface;
      final iconColor = disabled
          ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
          : destructive
          ? scheme.error
          : scheme.onSurfaceVariant;
      final iconTheme = IconThemeData(size: 22, color: iconColor);

      yield ListTile(
        enabled: !disabled,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        leading: element.image?.asWidget(iconTheme),
        title: Text(
          element.title ?? '',
          style: TextStyle(fontSize: 15, color: textColor),
        ),
        onTap: disabled
            ? null
            : () {
                Navigator.of(context).pop();
                element.callback();
              },
      );
      return;
    }

    if (element is Menu) {
      final iconTheme = IconThemeData(size: 22, color: scheme.onSurfaceVariant);
      yield ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        leading: element.image?.asWidget(iconTheme),
        title: Text(
          element.title ?? '',
          style: TextStyle(fontSize: 15, color: scheme.onSurface),
        ),
        trailing: Icon(
          Icons.chevron_right,
          size: 20,
          color: scheme.onSurfaceVariant,
        ),
        onTap: () => setState(() => _stack.add(element)),
      );
      return;
    }
  }
}
