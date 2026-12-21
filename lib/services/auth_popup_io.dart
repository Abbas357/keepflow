typedef AuthPopupResult = ({String? code, String? error});

class AuthPopup {
  static const callbackPage = '';

  static AuthPopup? open() => null;

  void go(String url) {}
  void focus() {}
  void close() {}
  Future<AuthPopupResult> get result async => (code: null, error: null);
}
