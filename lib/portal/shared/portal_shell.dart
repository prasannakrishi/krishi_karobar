import 'package:flutter/material.dart';

import '../../common/widgets/u_responsive.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/constants/colors.dart';
import 'portal_destination.dart';
import 'portal_planned_page.dart';

/// Responsive portal frame shared by the User and Admin portals.
///
/// - desktop (>= 1100): persistent, labelled sidebar
/// - tablet (600-1099): compact icon rail
/// - mobile (< 600): drawer + app bar
///
/// Breakpoints come from [UResponsive], which mirrors design/tokens.json.
class PortalShell extends StatefulWidget {
  const PortalShell({
    super.key,
    required this.title,
    required this.destinations,
    this.footer,
    this.compactFooter,
    this.actions = const [],
    this.initialId,
  });

  final String title;
  final List<PortalDestination> destinations;
  final Widget? footer;

  /// Shown at the bottom of the narrow icon rail (tablet) instead of [footer].
  final Widget? compactFooter;
  final List<Widget> actions;
  final String? initialId;

  @override
  State<PortalShell> createState() => _PortalShellState();
}

class _PortalShellState extends State<PortalShell> {
  late String _selectedId;

  List<PortalDestination> get _visible =>
      visibleDestinations(widget.destinations);

  @override
  void initState() {
    super.initState();
    _selectedId = resolveDestinationId(_visible, widget.initialId);
  }

  void _select(String id) {
    final next = resolveDestinationId(_visible, id);
    if (next == _selectedId) return;
    setState(() => _selectedId = next);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final visible = _visible;
    // Re-resolve every build: if a guard flips (e.g. after sign-out of a role)
    // the shell never keeps showing a destination that is no longer allowed.
    final currentId = resolveDestinationId(visible, _selectedId);
    final current = visible.isEmpty
        ? null
        : visible.firstWhere((d) => d.id == currentId);

    final body = current == null
        ? const SizedBox.shrink()
        : KeyedSubtree(
            key: ValueKey(current.id),
            child: current.isPlanned
                ? PortalPlannedPage(title: current.label(l10n))
                : Builder(builder: current.builder!),
          );

    if (UResponsive.isMobile(context)) {
      return Scaffold(
        appBar: AppBar(
          title: Text(current?.label(l10n) ?? widget.title),
          actions: widget.actions,
        ),
        drawer: Drawer(
          child: SafeArea(
            child: Column(
              children: [
                _Brand(title: widget.title),
                Expanded(
                  child: ListView(
                    children: [
                      for (final d in visible)
                        ListTile(
                          leading: Icon(d.icon),
                          title: Text(d.label(l10n)),
                          selected: d.id == currentId,
                          onTap: () {
                            Navigator.of(context).pop();
                            _select(d.id);
                          },
                        ),
                    ],
                  ),
                ),
                if (widget.footer != null) widget.footer!,
              ],
            ),
          ),
        ),
        body: body,
      );
    }

    final extended = UResponsive.isDesktop(context);

    return Scaffold(
      body: Row(
        children: [
          SafeArea(
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: UColors.lightSurface,
                border: Border(right: BorderSide(color: UColors.borderLight)),
              ),
              child: Column(
                children: [
                  if (extended)
                    SizedBox(width: 248, child: _Brand(title: widget.title)),
                  Expanded(
                    child: SizedBox(
                      width: extended ? 248 : 72,
                      child: ListView(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        children: [
                          for (final d in visible)
                            _SideItem(
                              destination: d,
                              label: d.label(l10n),
                              selected: d.id == currentId,
                              extended: extended,
                              onTap: () => _select(d.id),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (widget.footer != null && extended)
                    SizedBox(width: 248, child: widget.footer),
                  if (widget.compactFooter != null && !extended)
                    SizedBox(width: 72, child: widget.compactFooter),
                ],
              ),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                Material(
                  color: UColors.lightSurface,
                  child: SafeArea(
                    bottom: false,
                    child: SizedBox(
                      height: 56,
                      child: Row(
                        children: [
                          const SizedBox(width: 24),
                          Expanded(
                            child: Text(
                              current?.label(l10n) ?? widget.title,
                              style: Theme.of(context).textTheme.titleLarge,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ...widget.actions,
                          const SizedBox(width: 12),
                        ],
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(child: body),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            color: UColors.primaryDark,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _SideItem extends StatelessWidget {
  const _SideItem({
    required this.destination,
    required this.label,
    required this.selected,
    required this.extended,
    required this.onTap,
  });

  final PortalDestination destination;
  final String label;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? UColors.primaryDark : UColors.textSecondary;

    final tile = Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 48,
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          padding: EdgeInsets.symmetric(horizontal: extended ? 12 : 0),
          decoration: BoxDecoration(
            color: selected ? UColors.primaryLight : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: extended
                ? MainAxisAlignment.start
                : MainAxisAlignment.center,
            children: [
              Icon(destination.icon, color: color, size: 22),
              if (extended) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return extended ? tile : Tooltip(message: label, child: tile);
  }
}
