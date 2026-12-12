// Adapted from ccch1mneyyy/dsh-go for Mistnote, 2026-12-12. See THIRD_PARTY_NOTICES.md.
// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'package:flutter/material.dart';

import 'palette.dart';

@immutable
class AppAccent {
  const AppAccent({
    required this.id,
    required this.seed,
    required this.pressed,
    required this.container,
    required this.onContainer,
    required this.bubble,
    required this.glow,
    required this.seedDark,
    required this.pressedDark,
    required this.onSeedDark,
    required this.containerDark,
    required this.onContainerDark,
    required this.bubbleDark,
    required this.glowDark,
    required this.tintHue,
    required this.tintChroma,
    required this.haze,
    required this.hazeDark,
  });

  /// 持久化键:预设名,或 [customId] / [wallpaperId]。
  final String id;

  /// 浅色主色(色板上显示的颜色)。白字 ≥ 4.5。
  final Color seed;

  /// 浅色按下态。
  final Color pressed;

  /// 浅色:强调容器 / 其上前景(≥ 7)。
  final Color container;
  final Color onContainer;

  /// 浅色用户气泡:比页面深一档(OKLCH L 0.918),像轻轻按进纸里的一块。
  /// 气泡里只用主文字 / 次级文字(≥ 5.8),三级文字和主色在这里不过 AA。
  final Color bubble;

  /// 浅色背景光晕(使用时再乘透明度)。
  final Color glow;

  /// 深色主色:提亮版,配 [onSeedDark] 深墨字。
  final Color seedDark;
  final Color pressedDark;
  final Color onSeedDark;
  final Color containerDark;
  final Color onContainerDark;
  final Color bubbleDark;
  final Color glowDark;

  /// 中性色转到的色相(度)。雾蓝的中性色在 [NeutralTones.baseHue]。
  final double tintHue;

  /// 中性色的彩度倍数(雾蓝 = 1;石墨接近 0)。
  final double tintChroma;

  /// 左下角光晕(浅 / 深;使用时再乘透明度)。
  final Color haze;
  final Color hazeDark;

  /// 浅色主色上的文字。所有配色都是白字。
  Color get onSeed => const Color(0xFFFFFFFF);

  /// 按亮度取主色。
  Color seedFor(Brightness brightness) => brightness == Brightness.dark ? seedDark : seed;

  // ══ 预设 ══════════════════════════════════════════════════════════════

  /// 默认:雾蓝。DeepSeek 色相,低彩度。
  static const mist = AppAccent(
    id: 'mist',
    seed: Color(0xFF4B67B4),
    pressed: Color(0xFF3D569D),
    container: Color(0xFFDEE8FF),
    onContainer: Color(0xFF213262),
    bubble: Color(0xFFD9E4FD),
    glow: Color(0xFFABC3FC),
    seedDark: Color(0xFF97B1F0),
    pressedDark: Color(0xFF859EDC),
    onSeedDark: Color(0xFF121C34),
    containerDark: Color(0xFF2E3C5F),
    onContainerDark: Color(0xFFD8E1F6),
    bubbleDark: Color(0xFF293144),
    glowDark: Color(0xFF51679D),
    tintHue: NeutralTones.baseHue,
    tintChroma: 1,
    haze: Color(0xFFD5CBEB),
    hazeDark: Color(0xFF514765),
  );
}
