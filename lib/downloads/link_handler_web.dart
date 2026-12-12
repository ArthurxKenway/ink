import 'dart:async';

bool get linkHandlerSupported => false;
Future<void> handOffIfRunning(List<String> args) async {}
Stream<String> get incomingLinks => const Stream.empty();
void startLinkInbox() {}

class LinkStatus {
  const LinkStatus({this.ink = false, this.magnet = false, this.magnetElsewhere = false});
  final bool ink, magnet, magnetElsewhere;
}

Future<LinkStatus> linkStatus() async => const LinkStatus();
Future<bool> registerLinks() async => false;
Future<void> unregisterLinks({required bool removeMagnetKey}) async {}
Future<void> openDefaultAppsSettings() async {}
