import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/utils/customer_instructions.dart';
import 'package:tmassist/utils/source_page_parser.dart';

void main() {
  String row({
    String resolution = '1-Check the power 2-Replace the adapter',
    String next = 'Check the cable again',
    String description = 'The device is switched OFF',
    String nextLabel = 'Next Action',
    String resolutionLabel = 'Resolution Procedure',
  }) =>
      'LED Indicator: Power | Description: $description | '
      '$resolutionLabel: $resolution | $nextLabel: $next';

  TableBlock block(String line) => parsePageText(line).single as TableBlock;

  List<String> hiddenLabels(HiddenCustomerParts h) => [
    for (final f in h.fields) f.label,
  ];

  List<String> hiddenItems(TableBlock b, HiddenCustomerParts h) => [
    for (final i in h.items)
      b.line.substring(i.start - b.start, i.end - b.start),
  ];

  test('mentionsTmuc ignores case', () {
    expect(mentionsTmuc('Call TMUC'), isTrue);
    expect(mentionsTmuc('call tmuc.'), isTrue);
    expect(mentionsTmuc('Call the FTC'), isFalse);
  });

  test('nothing to hide in a row without TMUC', () {
    final b = block(row());
    expect(hiddenCustomerParts(b, const []).isEmpty, isTrue);
  });

  test('a Next Action with TMUC is hidden as a whole field', () {
    final b = block(row(next: 'Call TMUC if it stays off'));
    final h = hiddenCustomerParts(b, const []);
    expect(hiddenLabels(h), ['Next Action']);
    expect(h.items, isEmpty);
  });

  test('field labels are matched in any case', () {
    final b = block(
      row(
        next: 'call tmuc',
        nextLabel: 'next action',
        resolution: '1-Call TMUC 2-Check',
        resolutionLabel: 'RESOLUTION PROCEDURE',
      ),
    );
    final h = hiddenCustomerParts(b, const []);
    expect(hiddenLabels(h), ['next action']);
    expect(hiddenItems(b, h), ['1-Call TMUC']);
  });

  test('one numbered item is hidden, the others are untouched', () {
    final b = block(
      row(resolution: '1-Check 2-If it fails, call TMUC 3-Replace'),
    );
    final h = hiddenCustomerParts(b, const []);
    expect(h.fields, isEmpty);
    expect(hiddenItems(b, h), ['2-If it fails, call TMUC']);
  });

  test('when every item goes, the whole field goes', () {
    final b = block(row(resolution: '1-Call TMUC 2-Call TMUC again'));
    final h = hiddenCustomerParts(b, const []);
    expect(hiddenLabels(h), ['Resolution Procedure']);
    expect(h.items, isEmpty);
  });

  test('a value that is not numbered is one item', () {
    final b = block(row(resolution: 'Call TMUC. TMUC will set an appointment'));
    expect(hiddenLabels(hiddenCustomerParts(b, const [])), [
      'Resolution Procedure',
    ]);
    final plain = block(row(resolution: 'Restart the unit'));
    expect(hiddenCustomerParts(plain, const []).isEmpty, isTrue);
  });

  test('what the quote touches is never hidden', () {
    final b = block(
      row(
        resolution: '1-Check 2-If it fails, call TMUC 3-Call TMUC again',
        next: 'Call TMUC if it stays off',
      ),
    );
    final line = b.line;

    // The quote is in item 2: only item 3 goes; Next Action goes too.
    var ranges = locateQuote('If it fails call TMUC', line)!;
    var h = hiddenCustomerParts(b, ranges);
    expect(hiddenItems(b, h), ['3-Call TMUC again']);
    expect(hiddenLabels(h), ['Next Action']);

    // The quote is in Next Action: it stays; the two TMUC items go.
    ranges = locateQuote('Call TMUC if it stays off', line)!;
    h = hiddenCustomerParts(b, ranges);
    expect(hiddenLabels(h), isEmpty);
    expect(hiddenItems(b, h), [
      '2-If it fails, call TMUC',
      '3-Call TMUC again',
    ]);
  });

  test('TMUC in any other field is left alone', () {
    final b = block(row(description: 'Call TMUC about the device'));
    expect(hiddenCustomerParts(b, const []).isEmpty, isTrue);
  });
}
