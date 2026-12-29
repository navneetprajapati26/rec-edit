import 'dart:js_interop';

const canOpenLinks = true;

@JS('window.open')
external JSAny? _open(String url, String target, String features);

void openLink(String url) => _open(url, '_blank', 'noopener');
