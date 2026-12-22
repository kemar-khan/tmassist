import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmassist/utils/source_page_parser.dart';

/// The page text of every page in the data file, by id.
Map<String, String> _realPages() {
  final data =
      jsonDecode(File('assets/rag/rag_index.json').readAsStringSync())
          as Map<String, dynamic>;
  return {
    for (final c in data['chunks'] as List)
      (c as Map<String, dynamic>)['id'] as String: c['text'] as String,
  };
}

/// The text of each range, for readable expectations.
List<String> _pieces(String text, List<QuoteRange>? ranges) => [
  for (final r in ranges!) text.substring(r.start, r.end),
];

const _row =
    'LED Indicator: Power | Status: Light off | Description: The device is '
    'switched OFF | Resolution Procedure: 1-Check if power supply at RG is '
    'properly connected. 2-Turn ON power switch 3-If still OFF, try to use a '
    'different power source 4-Check if RG is ON 5-Wait 45sec for Solid Green '
    '| Investigation Result: Power indicator still OFF | Next Action: Call '
    'TMUC if power indicator is still OFF';

void main() {
  group('real pages', () {
    test('every page splits and rebuilds exactly', () {
      final pages = _realPages();
      expect(pages, hasLength(117));

      var plain = 0, table = 0, flow = 0, mixed = 0, withPicture = 0;
      for (final entry in pages.entries) {
        final split = splitPageText(entry.value);
        expect(
          joinPageText(split.pageText, split.picture),
          entry.value,
          reason: '${entry.key}: the picture description must not be lost',
        );
        if (split.picture != null) withPicture++;

        final blocks = parsePageText(split.pageText);
        expect(
          pageTextFromBlocks(blocks),
          split.pageText,
          reason: '${entry.key}: the blocks must rebuild the page',
        );
        // The offsets point at the same text.
        for (final b in blocks) {
          expect(
            split.pageText.substring(b.start, b.end),
            b.line,
            reason: entry.key,
          );
        }

        final kinds = {
          for (final b in blocks)
            if (b.line.trim().isNotEmpty) b.runtimeType,
        };
        final hasTable = kinds.contains(TableBlock);
        final hasFlow = kinds.contains(FlowBranchBlock);
        if (hasTable && hasFlow || kinds.length > 1) {
          mixed++;
        } else if (hasTable) {
          table++;
        } else if (hasFlow) {
          flow++;
        } else {
          plain++;
        }
      }

      // For information only.
      // ignore: avoid_print
      print(
        'pages: ${pages.length}  plain: $plain  table only: $table  '
        'flowchart only: $flow  mixed: $mixed  with a picture: $withPicture',
      );
    });

    test('the table rows and flowchart branches are found', () {
      final pages = _realPages();

      final p56 = parsePageText(splitPageText(pages['G56']!).pageText);
      expect(p56.whereType<TableBlock>(), hasLength(4));

      final p63 = parsePageText(splitPageText(pages['D63']!).pageText);
      final branches = p63.whereType<FlowBranchBlock>().toList();
      expect(branches, hasLength(6));
      expect(branches.first.question, "ONU LED Power can 'ON' ?");
      expect(branches.first.answer, 'No');
      expect(
        branches.first.result,
        'Change power adapter or power port or ONU',
      );
    });
  });

  group('splitPageText', () {
    test('with and without a picture description', () {
      final one = splitPageText('Page text\nPictures on the page: A photo.');
      expect(one.pageText, 'Page text');
      expect(one.picture, 'A photo.');

      final none = splitPageText('Page text only');
      expect(none.pageText, 'Page text only');
      expect(none.picture, isNull);
    });

    test('splits on the first marker only', () {
      final s = splitPageText(
        'A\nPictures on the page: one\nPictures on the page: two',
      );
      expect(s.pageText, 'A');
      expect(s.picture, 'one\nPictures on the page: two');
    });
  });

  group('parsePageText', () {
    test('normal text stays plain, blank lines too', () {
      const text =
          'Select navigator Maintain> Device Management > Show Device\n'
          '\n'
          'Click Search > OK';
      final blocks = parsePageText(text);
      expect(blocks.every((b) => b is PlainBlock), isTrue);
      expect(blocks, hasLength(3));
      expect(pageTextFromBlocks(blocks), text);
    });

    test('a table row has its fields and numbered items', () {
      final block = parsePageText(_row).single as TableBlock;
      expect(block.fields.map((f) => f.label), [
        'LED Indicator',
        'Status',
        'Description',
        'Resolution Procedure',
        'Investigation Result',
        'Next Action',
      ]);
      expect(block.fields[1].value, 'Light off');

      final steps = block.fields[3];
      expect(
        [for (final i in steps.items) _row.substring(i.start, i.end)],
        [
          '1-Check if power supply at RG is properly connected.',
          '2-Turn ON power switch',
          '3-If still OFF, try to use a different power source',
          '4-Check if RG is ON',
          '5-Wait 45sec for Solid Green',
        ],
      );
      expect(steps.items.every((i) => i.numbered), isTrue);

      // A value that is not numbered is one item: the whole value.
      expect(block.fields[1].items, hasLength(1));
      expect(block.fields[1].items.single.numbered, isFalse);
      expect(pageTextFromBlocks([block]), _row);
    });

    test('flowchart branches', () {
      const text =
          "ONU LED Power can 'ON' ? No -> Change power adapter or power port or ONU\n"
          "ONU LED Power can 'ON' ? Yes -> ONU LED Link Light 'ON' ?";
      final blocks = parsePageText(text).cast<FlowBranchBlock>();
      expect(blocks.map((b) => b.answer), ['No', 'Yes']);
      expect(blocks.map((b) => b.question).toSet(), {
        "ONU LED Power can 'ON' ?",
      });
      expect(blocks.last.result, "ONU LED Link Light 'ON' ?");
      expect(pageTextFromBlocks(blocks), text);
    });

    test(
      'lines that only look a little like a table or flowchart stay plain',
      () {
        for (final line in [
          'Home | Downloading | Browsing | Streaming',
          'Note: this is a note | and something else',
          'Status: Light off | but not a field',
          'START -> Install Barricade',
          'CHECK GAS - GAS DETECTOR -> If GAS?',
          'Is the light on? Check the cable and then replace it -> done',
          'Time 10:30 | 11:45',
          'A single Label: value line',
        ]) {
          expect(parsePageText(line).single, isA<PlainBlock>(), reason: line);
        }
      },
    );

    test('numbers that are not an in-order list stay one item', () {
      final block =
          parsePageText('A: 1-first 3-third | B: 5-alone').single as TableBlock;
      expect(block.fields[0].items, hasLength(1));
      expect(block.fields[1].items, hasLength(1));
    });
  });

  group('locateQuote', () {
    test('"router" matches "RG"', () {
      const page = 'Check that the RG is on and the LED is green';
      expect(_pieces(page, locateQuote('check that the router is on', page)), [
        'Check that the RG is on',
      ]);
    });

    test('list markers on the page and in the quote may be left out', () {
      const page = '1. Ethernet Cable is plugged in\n3) Wait here for a while';
      expect(_pieces(page, locateQuote('Ethernet Cable is plugged in', page)), [
        'Ethernet Cable is plugged in',
      ]);
      expect(_pieces(page, locateQuote('Wait here for a while', page)), [
        'Wait here for a while',
      ]);
      // A marker written in the quote, not on the page.
      const plain = 'Wait here for a while';
      expect(_pieces(plain, locateQuote('3) Wait here for a while', plain)), [
        'Wait here for a while',
      ]);
    });

    test('missing punctuation', () {
      const page = 'If still OFF, try to use a different power source.';
      expect(
        _pieces(
          page,
          locateQuote('if still off try to use a different power source', page),
        ),
        ['If still OFF, try to use a different power source'],
      );
    });

    test('a quote over two numbered items gives one piece for each', () {
      expect(
        _pieces(
          _row,
          locateQuote(
            'Check if power supply at RG is properly connected '
            'Turn ON power switch',
            _row,
          ),
        ),
        [
          'Check if power supply at RG is properly connected',
          'Turn ON power switch',
        ],
      );
      // The quote may keep the numbers.
      expect(
        _pieces(
          _row,
          locateQuote(
            '1-Check if power supply at RG is properly connected. '
            '2-Turn ON power switch',
            _row,
          ),
        ),
        [
          'Check if power supply at RG is properly connected',
          'Turn ON power switch',
        ],
      );
    });

    test('a quote over two lines gives one piece for each line', () {
      const page = 'First line text here\nSecond line text here';
      expect(
        _pieces(
          page,
          locateQuote('first line text here second line text', page),
        ),
        ['First line text here', 'Second line text'],
      );
    });

    test('a quote that is not on the page gives null', () {
      const page = 'Check that the RG is on and the LED is green';
      expect(locateQuote('replace the splitter right now', page), isNull);
      // Close, but one word is different.
      expect(locateQuote('check that the RG is off and the LED', page), isNull);
    });

    test('a quote in two places gives null', () {
      const page =
          'Normal operating condition\nOther\nNormal operating condition';
      expect(locateQuote('normal operating condition', page), isNull);
    });

    test('a quote of fewer than 3 words gives null', () {
      expect(locateQuote('Light off', 'Status Light off here'), isNull);
    });

    test('numbers that are part of the text must match', () {
      expect(locateQuote('LAN 1 To PG', 'Connect LAN 2 To PG now'), isNull);
      expect(
        _pieces(
          'Connect LAN 1 To PG now',
          locateQuote('LAN 1 To PG', 'Connect LAN 1 To PG now'),
        ),
        ['LAN 1 To PG'],
      );
      expect(
        locateQuote('run command 2 now', 'Please run command 3 now'),
        isNull,
      );
      expect(
        locateQuote('run command 2 now', 'Please run command 2 now'),
        isNotNull,
      );
      expect(locateQuote('TEL 2 is on', 'The TEL 1 is on'), isNull);
      expect(
        locateQuote('wait 45sec for green', 'Wait 30sec for green'),
        isNull,
      );
      expect(
        locateQuote('go to 192.168.1.1 now', 'Please go to 192.168.1.2 now'),
        isNull,
      );
    });

    test('a number in running text is not a list marker', () {
      // "LAN 1." is the end of a sentence, not a list marker: it cannot be left
      // out, so a quote without it does not match.
      const page = 'Use LAN 1. Then reboot the unit';
      expect(locateQuote('Use LAN Then reboot the unit', page), isNull);
      expect(
        _pieces(page, locateQuote('Use LAN 1 Then reboot the unit', page)),
        ['Use LAN 1. Then reboot the unit'],
      );
    });

    test('works on a real page', () {
      final page = splitPageText(_realPages()['D63']!).pageText;
      final ranges = locateQuote(
        'change power adapter or power port or ONU',
        page,
      );
      expect(_pieces(page, ranges), [
        'Change power adapter or power port or ONU',
      ]);
    });
  });

  group('analyseSource', () {
    const page = 'Check that the RG is on and the LED is green';
    const picture = 'A photo of the ONU front panel with the Power LED on.';

    test('no page text is unavailable', () {
      expect(
        analyseSource(raw: null, evidence: 'x y z').state,
        SourceState.unavailable,
      );
      expect(
        analyseSource(raw: '  \n ', evidence: 'x y z').state,
        SourceState.unavailable,
      );
    });

    test('the quote in the page text', () {
      final a = analyseSource(
        raw: '$page\nPictures on the page: $picture',
        evidence: 'the LED is green',
      );
      expect(a.state, SourceState.markedInPage);
      expect(a.pageRanges, isNotEmpty);
      expect(a.picture, picture);
    });

    test('the quote only in the picture description', () {
      final a = analyseSource(
        raw: '$page\nPictures on the page: $picture',
        evidence: 'front panel with the Power LED',
      );
      expect(a.state, SourceState.markedInPicture);
      expect(a.pageRanges, isEmpty);
      expect(a.pictureRanges, isNotEmpty);
    });

    test('the page text wins when the quote is in both', () {
      final a = analyseSource(
        raw: '$page\nPictures on the page: $page',
        evidence: 'the LED is green',
      );
      // In the picture text it is also found once, but the page comes first.
      expect(a.state, SourceState.markedInPage);
    });

    test('not found, and no quote', () {
      expect(
        analyseSource(raw: page, evidence: 'something that is not here').state,
        SourceState.notMarked,
      );
      expect(
        analyseSource(raw: page, evidence: '  ').state,
        SourceState.noQuote,
      );
    });
  });
}
