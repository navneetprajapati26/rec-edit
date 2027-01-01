class SystemInformation {
  SystemInformation({
    required this.macOSVersion,
    required this.deviceName,
    required this.processorArchitecture,
    required this.availableDisplayCount,
  });

  String macOSVersion;
  String deviceName;
  String processorArchitecture;
  int availableDisplayCount;
}
