/// The connection to the Discord app on this computer.
library;

export 'discord_pipe_stub.dart' if (dart.library.io) 'discord_pipe_io.dart';
