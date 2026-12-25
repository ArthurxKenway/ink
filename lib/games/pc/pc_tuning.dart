import 'dart:math' as math;

/// What Ink knows about this phone, for picking a game's settings.
class PcDevice {
  const PcDevice({this.gpu = '', this.adreno = 0, this.vulkan = 100, this.ramMb = 4096, this.chip = '', this.model = '', this.free = 0});

  /// "Adreno (TM) 740", "Mali-G715", …
  final String gpu;

  /// Qualcomm's model number, 0 for other makers.
  final int adreno;

  /// 101 for Vulkan 1.1, 103 for 1.3.
  final int vulkan;
  final int ramMb;
  final String chip;
  final String model;

  /// Bytes left where games and Windows live.
  final int free;

  factory PcDevice.fromJson(Map<String, dynamic> j) => PcDevice(
        gpu: '${j['gpu'] ?? ''}',
        adreno: (j['adreno'] as num?)?.toInt() ?? 0,
        vulkan: (j['vulkan'] as num?)?.toInt() ?? 100,
        ramMb: (j['ram'] as num?)?.toInt() ?? 4096,
        chip: '${j['chip'] ?? ''}',
        model: '${j['model'] ?? ''}',
        free: (j['free'] as num?)?.toInt() ?? 0,
      );

  /// Turnip, the open driver for Qualcomm's graphics, covers the 6, 7 and 8 series.
  bool get turnip => adreno >= 600 && adreno < 900;

  /// How much the phone can do: 0 modest, 1 middling, 2 strong.
  int get tier {
    int t;
    if (turnip) {
      final series = adreno ~/ 100, step = adreno % 100;
      t = switch (series) {
        8 => step >= 25 ? 2 : 1,
        7 => step >= 40 ? 2 : (step >= 25 ? 1 : 0),
        _ => step >= 50 ? 1 : 0,
      };
    } else {
      final mali = int.tryParse(RegExp(r'Mali-G(\d{3})\b').firstMatch(gpu)?.group(1) ?? '') ?? 0;
      if (gpu.contains('Immortalis') || (gpu.contains('Xclipse') && !gpu.contains('530') && !gpu.contains('540'))) {
        t = 2;
      } else {
        t = mali >= 710 ? 1 : 0;
      }
    }
    // Windows, the translator and the game all have to fit in memory.
    if (ramMb < 5500) t = math.min(t, 0);
    if (ramMb < 7500) t = math.min(t, 1);
    return t;
  }

  String get tierLabel => const ['Best with older and 2D games', 'Good for most games up to about 2015', 'Can run many big 3D games'][tier];
}

/// Smooth trades sharpness for frame rate, Sharp the other way round.
enum PcQuality {
  smooth('Smooth'),
  balanced('Balanced'),
  sharp('Sharp');

  const PcQuality(this.label);
  final String label;
}

/// How DirectX is turned into something the phone's graphics understand.
enum PcTranslator {
  dxvkNew('DXVK 2.4', 'dxvk', '2.4.1'),
  dxvkOld('DXVK 1.10', 'dxvk', '1.10.3'),
  wine('WineD3D', 'wined3d', null);

  const PcTranslator(this.label, this.id, this.version);
  final String label;
  final String id;
  final String? version;
}

/// How careful the translation of the game's code is. Careful runs more games, fast runs them faster.
enum PcCpu {
  stability('Most careful', 'STABILITY'),
  conservative('Careful', 'CONSERVATIVE'),
  intermediate('Even', 'INTERMEDIATE'),
  performance('Fastest', 'PERFORMANCE');

  const PcCpu(this.label, this.id);
  final String label;
  final String id;
}

T? _named<T extends Enum>(List<T> all, Object? name) => all.where((e) => e.name == name).firstOrNull;

/// What you chose for one game. Anything left null is Ink's to pick.
class PcSettings {
  PcSettings({
    this.quality = PcQuality.balanced,
    this.size,
    this.fps,
    this.turnip,
    this.translator,
    this.cpu,
    this.pulse = false,
    this.hud = 0,
    this.fill = false,
    this.own = false,
    this.log = false,
    this.env = '',
    this.attempt = 0,
  });

  PcQuality quality;

  /// "1280x720"
  String? size;

  /// Frames a second at most; 0 for no limit.
  int? fps;

  /// Turnip or the phone's own driver.
  bool? turnip;
  PcTranslator? translator;
  PcCpu? cpu;

  /// The older sound path, for games whose sound crackles.
  bool pulse;

  /// 0 no counter, 1 frame rate, 2 everything.
  int hud;

  /// Makes small windows fill the game's screen.
  bool fill;

  /// Gets a Windows folder to itself instead of the shared one.
  bool own;
  bool log;
  String env;

  /// Which of the fallbacks in [tune] this game is on, after it failed to start.
  int attempt;

  static const attempts = 3;

  Map<String, dynamic> toJson() => {
        if (quality != PcQuality.balanced) 'quality': quality.name,
        if (size != null) 'size': size,
        if (fps != null) 'fps': fps,
        if (turnip != null) 'turnip': turnip,
        if (translator != null) 'translator': translator!.name,
        if (cpu != null) 'cpu': cpu!.name,
        if (pulse) 'pulse': true,
        if (hud != 0) 'hud': hud,
        if (fill) 'fill': true,
        if (own) 'own': true,
        if (log) 'log': true,
        if (env.isNotEmpty) 'env': env,
        if (attempt != 0) 'attempt': attempt,
      };

  factory PcSettings.fromJson(Map<String, dynamic> j) => PcSettings(
        quality: _named(PcQuality.values, j['quality']) ?? PcQuality.balanced,
        size: RegExp(r'^\d{3,4}x\d{3,4}$').hasMatch('${j['size']}') ? j['size'] as String : null,
        fps: (j['fps'] as num?)?.toInt(),
        turnip: j['turnip'] as bool?,
        translator: _named(PcTranslator.values, j['translator']),
        cpu: _named(PcCpu.values, j['cpu']),
        pulse: j['pulse'] == true,
        hud: ((j['hud'] as num?)?.toInt() ?? 0).clamp(0, 2),
        fill: j['fill'] == true,
        own: j['own'] == true,
        log: j['log'] == true,
        env: j['env'] as String? ?? '',
        attempt: ((j['attempt'] as num?)?.toInt() ?? 0).clamp(0, attempts),
      );
}

/// What a game really starts with, once Ink has filled in what you left to it.
class PcPlan {
  const PcPlan({required this.size, required this.fps, required this.turnip, required this.translator, required this.cpu, required this.memoryMb});
  final String size;
  final int fps;
  final bool turnip;
  final PcTranslator translator;
  final PcCpu cpu;

  /// Graphics memory the game is told it has.
  final int memoryMb;

  String get summary => '${size.replaceFirst('x', ' × ')}  ·  ${fps == 0 ? 'no frame limit' : 'up to $fps fps'}  ·  ${turnip ? 'Turnip' : 'Phone’s driver'}  ·  ${translator.label}';

  /// The settings as the engine takes them.
  Map<String, dynamic> launch(PcSettings s) => {
        'screenSize': size,
        'graphicsDriver': '${turnip ? 'turnip' : 'vortek'},gladio',
        'graphicsDriverConfig': turnip ? 'maxDeviceMemory=$memoryMb|' : 'maxDeviceMemory=$memoryMb,asyncPipelineCreation=1|',
        'dxwrapper': translator.id,
        'dxwrapperConfig': translator.version == null ? 'VideoMemorySize=$memoryMb|' : 'version=${translator.version},framerate=$fps,maxDeviceMemory=$memoryMb|',
        'box64Preset': cpu.id,
        'audioDriver': s.pulse ? 'pulseaudio' : 'alsa',
        'forceFullscreen': s.fill ? '1' : '0',
        'hud': s.hud,
        'own': s.own,
        'log': s.log,
        'envVars': cleanEnv(s.env),
      };
}

/// Only NAME=value pairs, so a stray word can't upset the ones the engine sets.
String cleanEnv(String s) => s.split(RegExp(r'\s+')).where((w) => RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=\S*$').hasMatch(w)).join(' ');

const _sizes = ['854x480', '960x544', '1280x720', '1600x900', '1920x1080'];

/// The sizes to offer. The 4:3 ones are for games from before wide screens.
const pcSizes = ['640x480', '800x600', '1024x768', ..._sizes];

/// Settings for a game on this phone: yours where you chose, the best guess elsewhere.
///
/// Each failed start moves on one [PcSettings.attempt]: first the other graphics driver
/// and more careful code, then the older DXVK, then no Vulkan at all.
PcPlan tune(PcDevice d, PcSettings s) {
  final tier = d.tier;
  final step = switch (s.quality) { PcQuality.smooth => -1, PcQuality.balanced => 0, PcQuality.sharp => 1 };
  final sizeAt = (tier + 1 + step).clamp(0, _sizes.length - 1);

  // DXVK 2 needs Vulkan 1.3, which Turnip has and older phone drivers don't.
  var turnip = s.turnip ?? d.turnip;
  if (s.attempt >= 1 && s.turnip == null && d.turnip) turnip = false;
  if (s.attempt >= 2 && s.turnip == null) turnip = d.turnip;
  final vulkan13 = turnip || d.vulkan >= 103;
  final translator = s.translator ??
      switch (s.attempt) {
        0 || 1 => vulkan13 ? PcTranslator.dxvkNew : PcTranslator.dxvkOld,
        2 => PcTranslator.dxvkOld,
        _ => PcTranslator.wine,
      };
  final cpu = s.cpu ??
      switch (s.attempt) {
        0 => s.quality == PcQuality.smooth ? PcCpu.performance : PcCpu.intermediate,
        1 => PcCpu.conservative,
        _ => PcCpu.stability,
      };
  return PcPlan(
    size: s.size ?? _sizes[sizeAt],
    fps: s.fps ?? (tier == 0 && s.quality != PcQuality.smooth ? 30 : 60),
    turnip: turnip,
    translator: translator,
    cpu: cpu,
    // Shared with everything else on a phone, so leave most of it.
    memoryMb: d.ramMb < 5500 ? 1024 : (d.ramMb < 7500 ? 2048 : (d.ramMb < 11500 ? 3072 : 4096)),
  );
}

// ------------------------------------------------------------- finding the game in a folder

final _notGames = RegExp(
  r'(unins|uninst|setup|install|redist|vcredist|vc_redist|directx|dxsetup|dxwebsetup|dotnet|oalinst|physx|crash|report|helper|updater|patcher|config|settings|server|editor|benchmark|7z|unrar|cefsub|touchup|cleanup|activation|register|support|readme|manual)',
  caseSensitive: false,
);

String _file(String path) => path.substring(path.lastIndexOf('/') + 1);
String _bare(String path) => _file(path).replaceFirst(RegExp(r'\.[^.]*$'), '');
String _plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

/// Whether a program sets something up rather than being the game.
bool isInstaller(String path) => path.toLowerCase().endsWith('.msi') || RegExp(r'(setup|install)', caseSensitive: false).hasMatch(_bare(path)) && !RegExp(r'unins', caseSensitive: false).hasMatch(path);

/// Whether a program looks like something to play, not a tool that came with it.
bool isLikelyGame(String path) => !_notGames.hasMatch(_bare(path)) && !RegExp(r'/(_?commonredist|redist|directx|support|__installer)/', caseSensitive: false).hasMatch(path);

/// Programs with the likeliest to be the game first. [folder] is where the search began.
List<({String path, int size})> rankPrograms(Iterable<({String path, int size})> found, String folder) {
  final want = _plain(_file(folder));
  int score(({String path, int size}) f) {
    final name = _plain(_bare(f.path));
    var s = 0;
    if (!isLikelyGame(f.path)) s -= 1000;
    if (name.contains('launcher')) s -= 150;
    if (want.isNotEmpty && name.isNotEmpty) {
      if (name == want) {
        s += 300;
      } else if (want.contains(name) || name.contains(want)) {
        s += 200;
      }
      // "The Long Dark" is often tld.exe.
      final initials = _file(folder).split(RegExp(r'[^A-Za-z0-9]+')).where((w) => w.isNotEmpty).map((w) => w[0].toLowerCase()).join();
      if (initials.length > 1 && name == initials) s += 200;
    }
    // Near the top of its folder, and not tiny.
    final depth = '/'.allMatches(f.path.length > folder.length ? f.path.substring(folder.length) : '').length;
    s -= 25 * depth;
    s += math.min(100, (math.log(math.max(1, f.size / 1024)) * 10).round());
    return s;
  }

  final scored = [for (final f in found) (f: f, s: score(f))]..sort((a, b) => b.s != a.s ? b.s - a.s : a.f.path.compareTo(b.f.path));
  return [for (final x in scored) x.f];
}

/// A name for the game at [path]: its own, or its folder's when that says more.
String gameNameFor(String path) {
  final name = _bare(path);
  final parts = path.split('/')..removeLast();
  final generic = RegExp(r'^(launcher|start|game|play|run|main|bin|app|win|x64|x86|win64|win32|nw|index|client)?[\d_\- ]*(x64|x86|win64|win32|64|32)?$', caseSensitive: false);
  final inner = RegExp(r'^(bin(aries)?|win(64|32)?|x(64|86)|retail|release|build|game|system|exe)$', caseSensitive: false);
  final places = RegExp(r'^(download(s)?|games?|documents|0|drive_c|program files( \(x86\))?|)$', caseSensitive: false);
  String tidy(String s) => s
      .replaceAll(RegExp(r'[-_. ]*(win(64|32)?|x(64|86))?-?shipping$', caseSensitive: false), '')
      .replaceAll(RegExp(r'[_.]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  while (parts.isNotEmpty && inner.hasMatch(parts.last)) {
    parts.removeLast();
  }
  final folder = parts.isEmpty ? '' : parts.last;
  final initials = folder.split(RegExp(r'[^A-Za-z0-9]+')).where((w) => w.isNotEmpty).map((w) => w[0].toLowerCase()).join();
  final useFolder = folder.isNotEmpty && !places.hasMatch(folder) && (generic.hasMatch(name) || name.length <= 3 || name.toLowerCase() == initials || _plain(folder).contains(_plain(name)));
  final out = tidy(useFolder ? folder : name);
  return out.isEmpty ? name : out;
}
