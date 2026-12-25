/// A persistent Android document tree or iOS Files bookmark and its display
/// name. Neither platform guarantees access through a plain file path.
typedef DownloadFolder = ({String id, String name});

class DownloadPreferences {
  const DownloadPreferences({this.folder, this.askEveryTime = true});

  final DownloadFolder? folder;
  final bool askEveryTime;

  String? get destination => askEveryTime ? null : folder?.id;
}
