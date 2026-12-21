import 'dart:js_interop';

@JS('document.baseURI')
external String get _baseUri;

String pageBase() => _baseUri;

@JS('location.reload')
external void _reload();

/// A plain reload would open the old build again from the files kept on the device; this lets the new service worker take over first.
@JS('cashFlowReload')
external JSFunction? get _reloadIntoNewBuild;

void reloadPage() {
  final viaWorker = _reloadIntoNewBuild;
  if (viaWorker == null) return _reload();
  viaWorker.callAsFunction();
}

@JS('performance.mark')
external void _mark(String name);

/// Read by tool/measure_start.mjs, and by the page to know when to fetch the rest of the app (tool/web_cache_bust.dart).
void pageMark(String name) => _mark(name);
