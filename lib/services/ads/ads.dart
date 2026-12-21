/// The web and desktop apps get a stand-in that shows nothing, so they never load the ads plugin.
library;

export 'ads_none.dart' if (dart.library.io) 'ads_mobile.dart';
