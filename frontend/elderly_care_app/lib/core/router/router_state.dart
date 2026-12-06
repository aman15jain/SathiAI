import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The path of the screen on top, including screens opened with `push` (which go_router leaves
/// out of `currentConfiguration.uri`).
String currentPathOf(GoRouter router) {
  final config = router.routerDelegate.currentConfiguration;
  if (config.isEmpty) return '';
  final last = config.last;
  return (last is ImperativeRouteMatch ? last.matches : config).uri.path;
}

/// Knows whether a dialog, menu or bottom sheet is open on any of the app's navigators.
class OpenPopups extends ChangeNotifier {
  final _routes = <Route<dynamic>>{};

  /// Routes that went away with their navigator (a tab change, sign-out) are no longer active.
  bool get any => _routes.any((r) => r.isActive);

  /// Each navigator needs its own observer.
  NavigatorObserver observer() => _PopupObserver(this);

  void _opened(Route<dynamic>? route) {
    if (route is! PopupRoute) return;
    _routes.add(route);
    notifyListeners();
  }

  void _closed(Route<dynamic>? route) {
    if (_routes.remove(route)) notifyListeners();
  }
}

class _PopupObserver extends NavigatorObserver {
  _PopupObserver(this._popups);
  final OpenPopups _popups;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _popups._opened(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _popups._closed(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _popups._closed(route);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _popups._closed(oldRoute);
    _popups._opened(newRoute);
  }
}
