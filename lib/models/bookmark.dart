/// A saved web page (name + URL) for quick opening in the app.
class Bookmark {
  const Bookmark({required this.name, required this.url});

  factory Bookmark.fromJson(Map<String, dynamic> json) => Bookmark(
    name: json['name'] as String? ?? json['url'] as String,
    url: json['url'] as String,
  );

  final String name;
  final String url;

  Map<String, dynamic> toJson() => {'name': name, 'url': url};

  @override
  bool operator ==(Object other) =>
      other is Bookmark && other.name == name && other.url == url;

  @override
  int get hashCode => Object.hash(name, url);
}
