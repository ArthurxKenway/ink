/// The unblocking proxy needs sockets, so the desktop app.
class UnblockProxy {
  UnblockProxy._();
  static final instance = UnblockProxy._(), direct = UnblockProxy._();
  int? get port => null;
  String? get url => null;
  Future<int?> start() async => null;
}
