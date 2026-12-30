// TM wrote the service guide for customers, so some table rows tell the reader
// to call TMUC. The technician is the team TM sends, so the source sheet leaves
// those instructions out. This only decides what to leave out: the page text
// itself is never changed.

import 'source_page_parser.dart';

/// Whether [text] mentions TMUC (any case).
bool mentionsTmuc(String text) => text.toLowerCase().contains('tmuc');

/// The parts of one table row the source sheet does not show.
class HiddenCustomerParts {
  const HiddenCustomerParts({this.fields = const {}, this.items = const {}});

  /// Whole fields, label included.
  final Set<TableField> fields;

  /// Single items of a field that is otherwise shown.
  final Set<ItemSpan> items;

  bool get isEmpty => fields.isEmpty && items.isEmpty;
}

/// What to leave out of [block], given where the step's quote is ([ranges]):
///
/// - a "Next Action" field that mentions TMUC;
/// - in "Resolution Procedure", each item that mentions TMUC. A numbered item
///   is one item of the list, and a value that is not numbered is one item. The
///   other items keep their own numbers. When every item goes, the field goes
///   too, so its label is not left alone.
///
/// Whatever the quote touches (what the sheet marks as "This step") is never
/// left out, even if it mentions TMUC. Every other field and all other text is
/// shown as TM wrote it.
HiddenCustomerParts hiddenCustomerParts(
  TableBlock block,
  List<QuoteRange> ranges,
) {
  final marked = markedItems(block, ranges);
  final fields = <TableField>{};
  final items = <ItemSpan>{};

  String textOf(ItemSpan item) =>
      block.line.substring(item.start - block.start, item.end - block.start);

  for (final field in block.fields) {
    switch (field.label.trim().toLowerCase()) {
      case 'next action':
        if (mentionsTmuc(field.value) && !field.items.any(marked.contains)) {
          fields.add(field);
        }
      case 'resolution procedure':
        final hide = [
          for (final item in field.items)
            if (mentionsTmuc(textOf(item)) && !marked.contains(item)) item,
        ];
        if (hide.isEmpty) break;
        if (hide.length == field.items.length) {
          fields.add(field);
        } else {
          items.addAll(hide);
        }
    }
  }
  return HiddenCustomerParts(fields: fields, items: items);
}
