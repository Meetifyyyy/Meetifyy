import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Natural atmospheric lighting & 3D volumetric material palette for
/// [AppOpenScreen] — supporting both Golden-Hour Daylight and Moonlit Campus
/// Night so every tree, wood grain, ceramic glaze, book cover, stone, cast-iron
/// lantern, and grass blade shares the exact light temperature of the sky.
@immutable
class OpenScreenPalette {
  const OpenScreenPalette._({
    required this.skyZenith,
    required this.skyMid,
    required this.skyHorizon,
    required this.celestialCore,
    required this.celestialBloom,
    required this.valleyHaze,
    required this.cloudLight,
    required this.cloudShadow,
    required this.farHillLit,
    required this.farHillShade,
    required this.midHillLit,
    required this.midHillShade,
    required this.midHillRim,
    required this.hallWallLit,
    required this.hallWallSide,
    required this.hallRoofLit,
    required this.hallRoofSide,
    required this.hallWindowGlow,
    required this.barkLit,
    required this.barkMid,
    required this.barkShade,
    required this.foliageHighlight,
    required this.foliageMid,
    required this.foliageDeep,
    required this.meadowTop,
    required this.meadowMid,
    required this.meadowDeep,
    required this.grassBack,
    required this.grassMid,
    required this.grassSunTip,
    required this.grassFrontTip,
    required this.stemColor,
    required this.woodTopCenter,
    required this.woodTopEdge,
    required this.woodBarkLit,
    required this.woodBarkShade,
    required this.bookLowerLit,
    required this.bookLowerShade,
    required this.bookUpperLit,
    required this.bookUpperShade,
    required this.bookPageLit,
    required this.bookPageShade,
    required this.mugGlazeHighlight,
    required this.mugGlazeMid,
    required this.mugGlazeShade,
    required this.teaSurfaceLit,
    required this.teaSurfaceDeep,
    required this.stoneLit,
    required this.stoneShade,
    required this.lanternMetalHighlight,
    required this.lanternMetal,
    required this.lanternMetalShade,
    required this.lanternWarmCore,
    required this.lanternGroundCast,
    required this.pollenGlow,
    required this.mascotBounce,
    required this.groundShadow,
    required this.speechFill,
    required this.speechBorder,
    required this.speechShadow,
    required this.speechText,
    required this.buttonBorder,
    required this.dockShadow,
    required this.primaryPill,
    required this.primaryPillPressed,
    required this.primaryLabel,
    required this.accentPuck,
    required this.accentPuckIcon,
    required this.isDark,
  });

  factory OpenScreenPalette.of(MeetifyyColors colors) => colors.isDark ? _dark : _light;

  static const _light = OpenScreenPalette._(
    skyZenith: Color(0xFF3CAEF4),
    skyMid: Color(0xFF93DCFA),
    skyHorizon: Color(0xFFFFF2CF),
    celestialCore: Color(0xFFFFFDE8),
    celestialBloom: Color(0x66FFF4C2),
    valleyHaze: Color(0x52FFF9E6),
    cloudLight: Color(0xFFFFFFFF),
    cloudShadow: Color(0xFFDCEFFB),
    farHillLit: Color(0xFF83D47E),
    farHillShade: Color(0xFF4FA85E),
    midHillLit: Color(0xFF5CCB5A),
    midHillShade: Color(0xFF2B913F),
    midHillRim: Color(0xFFA6F075),
    hallWallLit: Color(0xFFFFF4E4),
    hallWallSide: Color(0xFFE3CEB4),
    hallRoofLit: Color(0xFFD9654C),
    hallRoofSide: Color(0xFFA64330),
    hallWindowGlow: Color(0xFFFFE599),
    barkLit: Color(0xFF966347),
    barkMid: Color(0xFF754932),
    barkShade: Color(0xFF4F2E1D),
    foliageHighlight: Color(0xFFA8F059),
    foliageMid: Color(0xFF43BA4B),
    foliageDeep: Color(0xFF1E7831),
    meadowTop: Color(0xFF45C750),
    meadowMid: Color(0xFF22913A),
    meadowDeep: Color(0xFF115925),
    grassBack: Color(0xFF208A38),
    grassMid: Color(0xFF34B347),
    grassSunTip: Color(0xFFA4F04D),
    grassFrontTip: Color(0xFF52CF50),
    stemColor: Color(0xFF228538),
    woodTopCenter: Color(0xFFF6DFBE),
    woodTopEdge: Color(0xFFDDBB90),
    woodBarkLit: Color(0xFF966243),
    woodBarkShade: Color(0xFF593521),
    bookLowerLit: Color(0xFF5D3B8C),
    bookLowerShade: Color(0xFF39205E),
    bookUpperLit: Color(0xFFE05A6D),
    bookUpperShade: Color(0xFFA33246),
    bookPageLit: Color(0xFFFFFBF2),
    bookPageShade: Color(0xFFE3D5BE),
    mugGlazeHighlight: Color(0xFFFFFFFF),
    mugGlazeMid: Color(0xFFD8F0F7),
    mugGlazeShade: Color(0xFF8BBCD1),
    teaSurfaceLit: Color(0xFFD98641),
    teaSurfaceDeep: Color(0xFF8A4517),
    stoneLit: Color(0xFFA3B4BF),
    stoneShade: Color(0xFF5C6E7B),
    lanternMetalHighlight: Color(0xFF5B7085),
    lanternMetal: Color(0xFF32414F),
    lanternMetalShade: Color(0xFF1B252E),
    lanternWarmCore: Color(0xFFFFF4BD),
    lanternGroundCast: Color(0x30FFE484),
    pollenGlow: Color(0xB8FFF7B2),
    mascotBounce: Color(0x29F54AE0),
    groundShadow: Color(0x47083014),
    speechFill: Color(0xFCFFFFFF),
    speechBorder: Color(0xFFFFFFFF),
    speechShadow: Color(0x2907283D),
    speechText: Color(0xFF0E1822),
    buttonBorder: Color(0x33FFFFFF),
    dockShadow: Color(0x36082E14),
    primaryPill: Color(0xFF121814),
    primaryPillPressed: Color(0xFF1E2836),
    primaryLabel: Color(0xFFFFFFFF),
    accentPuck: Color(0xFF2563EB),
    accentPuckIcon: Color(0xFFFFFFFF),
    isDark: false,
  );

  static const _dark = OpenScreenPalette._(
    // Rich twilight sapphire-to-violet sky (colorful & luminous, never grey-black!)
    skyZenith: Color(0xFF091030),
    skyMid: Color(0xFF182E6E),
    skyHorizon: Color(0xFF334E96),
    celestialCore: Color(0xFFF0FAFF),
    celestialBloom: Color(0x477AD4FF),
    valleyHaze: Color(0x425CE1E6),
    cloudLight: Color(0xFF314D8C),
    cloudShadow: Color(0xFF1D3161),
    // Jewel-toned twilight hills & glowing spring-emerald rims
    farHillLit: Color(0xFF217572),
    farHillShade: Color(0xFF134752),
    midHillLit: Color(0xFF25996E),
    midHillShade: Color(0xFF145949),
    midHillRim: Color(0xFF70F5B5),
    hallWallLit: Color(0xFF435882),
    hallWallSide: Color(0xFF293859),
    hallRoofLit: Color(0xFF78436B),
    hallRoofSide: Color(0xFF4A2745),
    hallWindowGlow: Color(0xFFFFDE7A),
    barkLit: Color(0xFF61453A),
    barkMid: Color(0xFF473129),
    barkShade: Color(0xFF2B1D18),
    // Vibrant moonlit spring-chartreuse & lush emerald canopies
    foliageHighlight: Color(0xFF72F59D),
    foliageMid: Color(0xFF29A870),
    foliageDeep: Color(0xFF125941),
    // Colorful, lush emerald-spring meadow & luminous lime-mint grass blades!
    meadowTop: Color(0xFF249E66),
    meadowMid: Color(0xFF16754E),
    meadowDeep: Color(0xFF0C4532),
    grassBack: Color(0xFF1B8258),
    grassMid: Color(0xFF2BB86E),
    grassSunTip: Color(0xFF91FFA8),
    grassFrontTip: Color(0xFF52EB8C),
    stemColor: Color(0xFF1F875B),
    woodTopCenter: Color(0xFF8F6F5B),
    woodTopEdge: Color(0xFF6B5041),
    woodBarkLit: Color(0xFF593E33),
    woodBarkShade: Color(0xFF30201B),
    bookLowerLit: Color(0xFF6847AB),
    bookLowerShade: Color(0xFF3D2670),
    bookUpperLit: Color(0xFFD6546E),
    bookUpperShade: Color(0xFF8C2D43),
    bookPageLit: Color(0xFFEDE4D5),
    bookPageShade: Color(0xFFBFB3A0),
    mugGlazeHighlight: Color(0xFFEBF9FF),
    mugGlazeMid: Color(0xFFA8D5E5),
    mugGlazeShade: Color(0xFF6391A6),
    teaSurfaceLit: Color(0xFFC97838),
    teaSurfaceDeep: Color(0xFF7A3E14),
    stoneLit: Color(0xFF4E687D),
    stoneShade: Color(0xFF293947),
    lanternMetalHighlight: Color(0xFF4B647D),
    lanternMetal: Color(0xFF283847),
    lanternMetalShade: Color(0xFF141D26),
    lanternWarmCore: Color(0xFFFFEC9E),
    lanternGroundCast: Color(0x5EFFD166),
    pollenGlow: Color(0xF2FFE875),
    mascotBounce: Color(0x4DF54AE0),
    groundShadow: Color(0x80041F15),
    speechFill: Color(0xFAF7FAFF),
    speechBorder: Color(0xCCBEE3FF),
    speechShadow: Color(0x59030A1F),
    speechText: Color(0xFF0D1724),
    buttonBorder: Color(0x4560A5FA),
    dockShadow: Color(0x80020D1A),
    primaryPill: Color(0xFFF6FAFF),
    primaryPillPressed: Color(0xFFE0ECFA),
    primaryLabel: Color(0xFF0B1526),
    accentPuck: Color(0xFF2563EB),
    accentPuckIcon: Color(0xFFFFFFFF),
    isDark: true,
  );

  final Color skyZenith;
  final Color skyMid;
  final Color skyHorizon;
  final Color celestialCore;
  final Color celestialBloom;
  final Color valleyHaze;
  final Color cloudLight;
  final Color cloudShadow;
  final Color farHillLit;
  final Color farHillShade;
  final Color midHillLit;
  final Color midHillShade;
  final Color midHillRim;
  final Color hallWallLit;
  final Color hallWallSide;
  final Color hallRoofLit;
  final Color hallRoofSide;
  final Color hallWindowGlow;
  final Color barkLit;
  final Color barkMid;
  final Color barkShade;
  final Color foliageHighlight;
  final Color foliageMid;
  final Color foliageDeep;
  final Color meadowTop;
  final Color meadowMid;
  final Color meadowDeep;
  final Color grassBack;
  final Color grassMid;
  final Color grassSunTip;
  final Color grassFrontTip;
  final Color stemColor;
  final Color woodTopCenter;
  final Color woodTopEdge;
  final Color woodBarkLit;
  final Color woodBarkShade;
  final Color bookLowerLit;
  final Color bookLowerShade;
  final Color bookUpperLit;
  final Color bookUpperShade;
  final Color bookPageLit;
  final Color bookPageShade;
  final Color mugGlazeHighlight;
  final Color mugGlazeMid;
  final Color mugGlazeShade;
  final Color teaSurfaceLit;
  final Color teaSurfaceDeep;
  final Color stoneLit;
  final Color stoneShade;
  final Color lanternMetalHighlight;
  final Color lanternMetal;
  final Color lanternMetalShade;
  final Color lanternWarmCore;
  final Color lanternGroundCast;
  final Color pollenGlow;
  final Color mascotBounce;
  final Color groundShadow;
  final Color speechFill;
  final Color speechBorder;
  final Color speechShadow;
  final Color speechText;
  final Color buttonBorder;
  final Color dockShadow;
  final Color primaryPill;
  final Color primaryPillPressed;
  final Color primaryLabel;
  final Color accentPuck;
  final Color accentPuckIcon;
  final bool isDark;
}
