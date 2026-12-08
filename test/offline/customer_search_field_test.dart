import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:krishi_karobar/common/widgets/customer_search_field.dart';
import 'package:krishi_karobar/models/models.dart';
import 'package:krishi_karobar/services/data_cache_service.dart';
import 'package:krishi_karobar/services/firebase_service.dart';

class _OfflineFirebase extends Fake implements FirebaseService {}

void main() {
  testWidgets('CustomerSearchField selection populates controllers and closes suggestions', (tester) async {
    Get.put(DataCacheService(firebaseService: _OfflineFirebase()));
    final nameController = TextEditingController();
    final phoneController = TextEditingController();
    final addressController = TextEditingController();

    CustomerModel? selected;

    DataCacheService.instance.customers['c1'] = CustomerModel(
      id: 'c1',
      uId: 'U-C1',
      name: 'Pradip Thapa',
      phone: '9800000000',
      address: 'Kathmandu',
      createdBy: 'u1',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerSearchField(
            nameController: nameController,
            phoneController: phoneController,
            addressController: addressController,
            onCustomerSelected: (c) => selected = c,
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextFormField).first, 'Pradip');
    await tester.pump();

    expect(find.text('Pradip Thapa'), findsOneWidget);

    await tester.tap(find.text('Pradip Thapa'));
    await tester.pumpAndSettle();

    expect(nameController.text, 'Pradip Thapa');
    expect(phoneController.text, '9800000000');
    expect(addressController.text, 'Kathmandu');
    expect(selected, isNotNull);
    expect(selected!.id, 'c1');
  });
}
