/// Visual rendering styles available for the main player waveform.
enum WaveformStyle {
  classic(
    'classic',
    'Classic',
    'Dense bars with enhanced background and playhead',
  ),
  reflection(
    'reflection',
    'Reflection',
    'Spaced pill bars with a soft lower reflection',
  ),
  dualLayer(
    'dualLayer',
    'Dual-Layer',
    'Translucent peak envelope over a bright RMS core',
  ),
  ribbon(
    'ribbon',
    'Ribbon',
    'Smooth translucent curve with glowing edges',
  ),
  bottom(
    'bottom',
    'Bottom',
    'Crisp album art above a compact waveform at the base',
  );

  const WaveformStyle(this.key, this.label, this.description);

  /// Stable key persisted in SharedPreferences.
  final String key;

  /// Short display name shown in Settings.
  final String label;

  /// Concise description shown in the Settings picker.
  final String description;

  static WaveformStyle fromKey(String? key) {
    return WaveformStyle.values.firstWhere(
      (style) => style.key == key,
      orElse: () => WaveformStyle.classic,
    );
  }
}
