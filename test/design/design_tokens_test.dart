import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/design/design_tokens.g.dart';
import 'package:krishi_karobar/utils/constants/colors.dart';

void main() {
  test('generated tokens mirror the existing UColors (no visual change)', () {
    expect(DesignTokens.colorPrimary, UColors.primary);
    expect(DesignTokens.colorPrimaryDark, UColors.primaryDark);
    expect(DesignTokens.colorPrimaryLight, UColors.primaryLight);
    expect(DesignTokens.colorSecondary, UColors.secondary);
    expect(DesignTokens.colorAccent, UColors.accent);
    expect(DesignTokens.colorWarning, UColors.warning);
    expect(DesignTokens.colorError, UColors.error);
    expect(DesignTokens.colorInfo, UColors.info);
    expect(DesignTokens.colorTextPrimary, UColors.textPrimary);
    expect(DesignTokens.colorTextSecondary, UColors.textSecondary);
  });

  test('forest scale anchors on the primary colour', () {
    expect(DesignTokens.forest800, DesignTokens.colorPrimary);
    expect(DesignTokens.forest900, DesignTokens.colorPrimaryDark);
  });

  test('breakpoints equal the UResponsive cut-offs', () {
    expect(DesignTokens.breakpointTablet, 600);
    expect(DesignTokens.breakpointDesktop, 1100);
  });
}
