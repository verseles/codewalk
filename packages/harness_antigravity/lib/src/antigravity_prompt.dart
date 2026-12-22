import 'dart:convert';

typedef AntigravityImage = ({String mimeType, List<int> bytes});
typedef AntigravityResource = ({Uri uri, String mimeType, String text});

/// The content blocks of a prompt.
List<Map<String, Object?>> antigravityPrompt(
  String text,
  Iterable<AntigravityImage> images,
  Iterable<AntigravityResource> resources,
) => [
  if (text.isNotEmpty) {'type': 'text', 'text': text},
  for (final image in images)
    {
      'type': 'image',
      'mimeType': image.mimeType,
      'data': base64Encode(image.bytes),
    },
  for (final resource in resources)
    {
      'type': 'resource',
      'resource': {
        'uri': resource.uri.toString(),
        'mimeType': resource.mimeType,
        'text': resource.text,
      },
    },
];
