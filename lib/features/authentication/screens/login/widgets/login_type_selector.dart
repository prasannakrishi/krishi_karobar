import 'package:flutter/material.dart';

import 'package:krishi_karobar/features/authentication/controllers/admin_login_guard.dart';
import 'package:krishi_karobar/utils/constants/colors.dart';

/// Compact `User Login | Admin Login` switch for the web login screen.
///
/// Purely a selector: it reports the choice and nothing else. Whether Admin
/// Login is actually allowed is decided after OTP verification.
class ULoginTypeSelector extends StatelessWidget {
  const ULoginTypeSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final LoginType value;
  final ValueChanged<LoginType> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<LoginType>(
      showSelectedIcon: false,
      expandedInsets: EdgeInsets.zero,
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: UColors.primary,
        selectedForegroundColor: Colors.white,
      ).copyWith(visualDensity: VisualDensity.compact),
      segments: const [
        ButtonSegment<LoginType>(
          value: LoginType.user,
          label: Text('User Login'),
        ),
        ButtonSegment<LoginType>(
          value: LoginType.admin,
          label: Text('Admin Login'),
        ),
      ],
      selected: {value},
      onSelectionChanged: (selection) {
        if (enabled) onChanged(selection.first);
      },
    );
  }
}
