# Citation map schema

Store the map as UTF-8 JSON:

```json
{
  "citations": [
    {
      "paragraphId": "00100036",
      "marker": "[1-3]",
      "recordNumbers": [1, 2, 3]
    },
    {
      "paragraphContains": "Native dry vermilion is",
      "marker": "[4,5]",
      "recordNumbers": [4, 5]
    }
  ],
  "bibliography": {
    "heading": "References",
    "nextHeading": "Figure legends",
    "referencePattern": "^\\d+\\.\\s",
    "expectedCount": 15
  }
}
```

## Requirements

- Provide exactly one of `paragraphId` or `paragraphContains` per citation item.
- Make `paragraphContains` unique in the document.
- Keep each `marker` inside one Word text run. The script deliberately stops when it cannot find the literal marker.
- List grouped citations in the displayed order.
- Repeat an item when the same marker appears more than once in one paragraph.
- Ensure every `recordNumbers` value exists as `<rec-number>` in the EndNote XML and as the same record number in the `.enl` library.
- Set `referencePattern` to match only static bibliography paragraphs between `heading` and `nextHeading`.
- Set `expectedCount` to the number of visible static bibliography entries.

The script preserves the marker text as the field's cached display result. EndNote replaces that cache when the user changes style and updates citations.
