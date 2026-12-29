import 'package:flutter_test/flutter_test.dart';
import 'package:enterprise_auth_mobile/core/utils/zpl_generator.dart';

void main() {
  group('ZplGenerator Palette & Crate Space Optimization', () {
    test('compact palette renders single label with QR fitting inside bounds', () {
      final manifest = {
        'IPLSO261200001': {
          'items': [
            {'itemCode': '33699', 'weight': '12.500'},
            {'itemCode': '33700', 'weight': '8.250'},
          ],
        },
      };

      final zpl = ZplGenerator.generatePaletteLabel(
        soCount: 1,
        customerName: 'TEST CUSTOMER',
        deliveryDate: '2026-12-29',
        totalWeight: 20.75,
        unit: 'KG',
        qrData: 'PALETTE|202612291000|IPLSO261200001:TEST:2026-12-29:33699:12.500',
        manifest: manifest,
      );

      expect('^XA'.allMatches(zpl).length, 1);
      expect(zpl, contains('SO: IPLSO261200001'));
      expect(zpl, contains('33699'));
      expect(zpl, contains('33700'));
      expect(zpl, isNot(contains('PALETTE QR LABEL')));

      final match = RegExp(r'\^FO(\d+),(\d+)\^BQN,2,(\d+)\^FDQA,').firstMatch(zpl);
      expect(match, isNotNull);
      final x = int.parse(match!.group(1)!);
      final y = int.parse(match.group(2)!);
      expect(x, greaterThanOrEqualTo(40));
      expect(x, lessThan(740));
      expect(y, lessThan(620));
    });

    test('large palette uses 2-column manifest + dedicated QR page without dropping items', () {
      final manifest = <String, Map<String, dynamic>>{};
      for (int s = 1; s <= 5; s++) {
        manifest['IPLSO26120000$s'] = {
          'items': List.generate(
            4,
            (i) => {'itemCode': 'SKU-$s-$i', 'weight': '5.000'},
          ),
        };
      }

      final qrData = List.filled(20, 'IPLSO261200001:CUST:2026-12-29:SKU-1-0:5.000').join(';');
      final zpl = ZplGenerator.generatePaletteLabel(
        soCount: 5,
        customerName: 'LARGE CUSTOMER',
        deliveryDate: '2026-12-29',
        totalWeight: 100.0,
        unit: 'KG',
        qrData: qrData,
        manifest: manifest,
      );

      // Should have manifest page(s) + dedicated PALETTE QR LABEL page
      expect('^XA'.allMatches(zpl).length, greaterThanOrEqualTo(2));
      expect(zpl, contains('PALETTE QR LABEL'));
      expect(zpl, contains('CONT.'));

      // Every single SO and SKU must be present (zero silent truncation)
      for (int s = 1; s <= 5; s++) {
        expect(zpl, contains('SO: IPLSO26120000$s'));
        for (int i = 0; i < 4; i++) {
          expect(zpl, contains('SKU-$s-$i'));
        }
      }
    });

    test('crate switches to dedicated QR page when QR payload is too dense for inline', () {
      final items = [
        {'itemCode': '33699', 'weight': '10.000'},
      ];
      final hugeQr = 'CRATE|' + List.filled(40, 'SKU12345:10.000:1.000').join(',');

      final zpl = ZplGenerator.generateCrateLabel(
        soNumber: 'IPLSO261200001',
        customerName: 'CUSTOMER',
        deliveryDate: '2026-12-29',
        items: items,
        unit: 'KG',
        qrData: hugeQr,
      );

      expect(zpl, contains('CRATE QR LABEL'));
      expect('^XA'.allMatches(zpl).length, 2);
    });
  });
}
