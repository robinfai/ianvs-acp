part of 'app.dart';

class _PendingDeepLinkRequest {
  _PendingDeepLinkRequest({
    required this.key,
    required this.token,
    required this.request,
    required this.handlerEpoch,
  });

  final String key;
  final Object token;
  final DeepLinkRequest request;
  final int handlerEpoch;
  bool resumeStarted = false;
}

mixin _AppDeepLinks on State<AcpClientApp> {
  static const MethodChannel _deepLinkChannel = MethodChannel(
    'ianvs_acp/deep_links',
  );
  static const int _maxDeepLinkConfirmations = 8;
  static const int _maxInFlightDeepLinks = 8;
  static Object? _deepLinkHandlerOwner;

  // Platform deep-link handlers can move between State instances while a
  // restore is still in flight. Keep token-guarded dedupe process-wide so a
  // replacement State cannot start the same external operation twice.
  static final Map<String, Object> _inFlightDeepLinks = <String, Object>{};
  final Queue<_PendingDeepLinkRequest> _pendingDeepLinkRequests =
      Queue<_PendingDeepLinkRequest>();
  _PendingDeepLinkRequest? _activeDeepLinkRequest;
  Object? _activeDeepLinkDrainToken;
  bool _deepLinkHandlerInstalled = false;
  bool _initialDeepLinksLoaded = false;
  final Object _deepLinkHandlerToken = Object();
  int _deepLinkHandlerEpoch = 0;
  Object? _activeDeepLinkDialogToken;
  Route<dynamic>? _activeDeepLinkDialogRoute;

  GlobalKey<NavigatorState> get _navigatorKey;
  void _showSnackBar(String message);
  Future<bool> _resumeFromStartupOptions(
    StartupOptions options, {
    bool trustExplicitTemplate = true,
    bool Function()? isCurrentRequest,
    VoidCallback? onResumeStarted,
  });

  void _setupDeepLinkHandling() {
    if (widget.controller != null || _deepLinkHandlerInstalled) return;
    final handlerEpoch = ++_deepLinkHandlerEpoch;
    _deepLinkHandlerInstalled = true;
    _deepLinkHandlerOwner = _deepLinkHandlerToken;
    _deepLinkChannel.setMethodCallHandler((call) async {
      if (!_ownsDeepLinkHandler(handlerEpoch)) return null;
      if (call.method != 'openDeepLink') return null;
      final rawLink = call.arguments;
      if (rawLink is String) {
        unawaited(_handleDeepLink(rawLink, handlerEpoch));
      }
      return null;
    });
    if (!_initialDeepLinksLoaded) {
      _initialDeepLinksLoaded = true;
      unawaited(_loadInitialDeepLinks(handlerEpoch));
    }
  }

  void _teardownDeepLinkHandling() {
    if (!_deepLinkHandlerInstalled) return;
    _deepLinkHandlerInstalled = false;
    _deepLinkHandlerEpoch += 1;
    _activeDeepLinkDrainToken = null;
    while (_pendingDeepLinkRequests.isNotEmpty) {
      _releaseDeepLinkRequest(_pendingDeepLinkRequests.removeFirst());
    }
    final activeRequest = _activeDeepLinkRequest;
    if (activeRequest != null) {
      if (!activeRequest.resumeStarted) {
        _releaseDeepLinkRequest(activeRequest);
      }
      _activeDeepLinkRequest = null;
    }
    final activeDialogRoute = _activeDeepLinkDialogRoute;
    _activeDeepLinkDialogToken = null;
    _activeDeepLinkDialogRoute = null;
    if (activeDialogRoute != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navigator = activeDialogRoute.navigator;
        if (navigator != null && activeDialogRoute.isActive) {
          navigator.removeRoute(activeDialogRoute, false);
        }
      });
    }
    if (identical(_deepLinkHandlerOwner, _deepLinkHandlerToken)) {
      _deepLinkHandlerOwner = null;
      _deepLinkChannel.setMethodCallHandler(null);
    }
  }

  bool _ownsDeepLinkHandler(int handlerEpoch) {
    return mounted &&
        _deepLinkHandlerInstalled &&
        widget.controller == null &&
        _deepLinkHandlerEpoch == handlerEpoch &&
        identical(_deepLinkHandlerOwner, _deepLinkHandlerToken);
  }

  Future<void> _loadInitialDeepLinks(int handlerEpoch) async {
    try {
      final rawLinks = await _deepLinkChannel.invokeMethod<List<Object?>>(
        'getInitialDeepLinks',
      );
      if (!_ownsDeepLinkHandler(handlerEpoch)) return;
      if (rawLinks == null) return;
      for (final rawLink in rawLinks) {
        if (!_ownsDeepLinkHandler(handlerEpoch)) return;
        if (rawLink is String) {
          await _handleDeepLink(rawLink, handlerEpoch);
          if (!_ownsDeepLinkHandler(handlerEpoch)) return;
        }
      }
    } on MissingPluginException catch (_) {
      return;
    } on PlatformException catch (_) {
      return;
    }
  }

  Future<void> _handleDeepLink(String rawLink, int handlerEpoch) async {
    if (!_ownsDeepLinkHandler(handlerEpoch)) return;
    final normalizedLink = rawLink.trim();
    if (normalizedLink.isEmpty) return;
    final request = StartupOptions.fromDeepLink(normalizedLink);
    if (request == null) return;
    if (!request.requiresConfirmation) return;

    final key = _deepLinkRequestKey(request);
    if (_inFlightDeepLinks.containsKey(key)) return;
    if (_inFlightDeepLinks.length >= _maxInFlightDeepLinks) return;
    final requestToken = Object();
    _inFlightDeepLinks[key] = requestToken;

    final confirmationCount =
        _pendingDeepLinkRequests.length +
        (_activeDeepLinkDrainToken == null ? 0 : 1);
    if (confirmationCount >= _maxDeepLinkConfirmations) {
      if (identical(_inFlightDeepLinks[key], requestToken)) {
        _inFlightDeepLinks.remove(key);
      }
      return;
    }
    _pendingDeepLinkRequests.add(
      _PendingDeepLinkRequest(
        key: key,
        token: requestToken,
        request: request,
        handlerEpoch: handlerEpoch,
      ),
    );
    unawaited(_drainDeepLinkConfirmationQueue());
  }

  String _deepLinkRequestKey(DeepLinkRequest request) {
    final canonical = jsonEncode(<Object?>[
      'session',
      request.sessionId,
      request.cwd,
      request.agentName,
      request.sessionTemplateId,
      request.sessionTemplateVersion?.toString(),
      request.validationErrors,
    ]);
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  void _releaseDeepLinkRequest(_PendingDeepLinkRequest pending) {
    if (identical(_inFlightDeepLinks[pending.key], pending.token)) {
      _inFlightDeepLinks.remove(pending.key);
    }
  }

  Future<void> _drainDeepLinkConfirmationQueue() async {
    if (_activeDeepLinkDrainToken != null ||
        !_ownsDeepLinkHandler(_deepLinkHandlerEpoch)) {
      return;
    }
    if (_navigatorKey.currentContext == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_drainDeepLinkConfirmationQueue());
      });
      return;
    }

    final drainToken = Object();
    _activeDeepLinkDrainToken = drainToken;
    try {
      while (_pendingDeepLinkRequests.isNotEmpty &&
          identical(_activeDeepLinkDrainToken, drainToken) &&
          _ownsDeepLinkHandler(_deepLinkHandlerEpoch)) {
        final pending = _pendingDeepLinkRequests.removeFirst();
        _activeDeepLinkRequest = pending;
        try {
          if (!_ownsDeepLinkHandler(pending.handlerEpoch)) continue;
          final dialogContext = _navigatorKey.currentContext;
          if (dialogContext == null || !dialogContext.mounted) return;
          final confirmationToken = Object();
          final confirmed = await showDialog<bool>(
            context: dialogContext,
            barrierDismissible: false,
            builder: (context) {
              _activeDeepLinkDialogToken = confirmationToken;
              _activeDeepLinkDialogRoute = ModalRoute.of(context);
              return DeepLinkConfirmationDialog(request: pending.request);
            },
          );
          if (identical(_activeDeepLinkDialogToken, confirmationToken)) {
            _activeDeepLinkDialogToken = null;
            _activeDeepLinkDialogRoute = null;
          }
          if (!_ownsDeepLinkHandler(pending.handlerEpoch)) return;
          if (confirmed != true) continue;
          final request = pending.request;
          DeepLinkWorkspaceValidation workspace;
          try {
            workspace = await widget.deepLinkWorkspaceValidator(request.cwd);
          } on Object catch (error) {
            if (!_ownsDeepLinkHandler(pending.handlerEpoch)) return;
            _showSnackBar('Could not open external session: $error');
            continue;
          }
          if (!_ownsDeepLinkHandler(pending.handlerEpoch)) return;
          if (workspace.errors.isNotEmpty) {
            _showSnackBar(
              'Could not open external session: ${workspace.errors.join(' ')}',
            );
            continue;
          }
          try {
            await _resumeFromStartupOptions(
              StartupOptions(
                resumeSessionId: request.sessionId,
                resumeCwd: workspace.path,
                resumeAgentName: request.agentName,
                resumeSessionTemplateId: request.sessionTemplateId,
                resumeSessionTemplateVersion: request.sessionTemplateVersion,
              ),
              trustExplicitTemplate: false,
              isCurrentRequest: () =>
                  _ownsDeepLinkHandler(pending.handlerEpoch) &&
                  identical(_activeDeepLinkDrainToken, drainToken) &&
                  identical(_activeDeepLinkRequest, pending),
              onResumeStarted: () => pending.resumeStarted = true,
            );
          } on Object catch (error) {
            if (_ownsDeepLinkHandler(pending.handlerEpoch)) {
              _showSnackBar('Could not open external session: $error');
            }
          }
        } finally {
          _releaseDeepLinkRequest(pending);
          if (identical(_activeDeepLinkRequest, pending)) {
            _activeDeepLinkRequest = null;
          }
        }
      }
    } finally {
      if (identical(_activeDeepLinkDrainToken, drainToken)) {
        _activeDeepLinkDrainToken = null;
        if (_pendingDeepLinkRequests.isNotEmpty &&
            _ownsDeepLinkHandler(_deepLinkHandlerEpoch)) {
          unawaited(_drainDeepLinkConfirmationQueue());
        }
      }
    }
  }
}
