import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_karobar/portal/shared/portal_destination.dart';

PortalDestination d(String id, {bool allowed = true}) => PortalDestination(
  id: id,
  icon: Icons.circle,
  label: (_) => id,
  isAllowed: () => allowed,
);

void main() {
  test('hidden destinations are filtered out, order preserved', () {
    final visible = visibleDestinations([d('a'), d('b', allowed: false), d('c')]);
    expect(visible.map((e) => e.id), ['a', 'c']);
  });

  test('unknown or hidden id resolves to the first visible one', () {
    final visible = visibleDestinations([d('a'), d('b', allowed: false), d('c')]);
    expect(resolveDestinationId(visible, 'c'), 'c');
    expect(resolveDestinationId(visible, 'b'), 'a');
    expect(resolveDestinationId(visible, 'nope'), 'a');
    expect(resolveDestinationId(visible, null), 'a');
  });

  test('nothing visible resolves to empty', () {
    expect(resolveDestinationId(const [], 'a'), '');
  });

  test('a destination without a builder is planned', () {
    expect(d('a').isPlanned, isTrue);
  });
}
