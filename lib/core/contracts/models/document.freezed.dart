// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'document.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$Document {

 DocumentId get id; String get title; DateTime get createdAt; DateTime get updatedAt;/// Number of pages in the document. Always at least one.
 int get pageCount;/// Size of the stored PDF in bytes.
 int get sizeInBytes;/// Where the PDF lives, relative to the library folder.
///
/// A library-relative address rather than a device path: the same document
/// resolves to a real file on iOS and to a MediaStore item on Android, and
/// a stored absolute path would be wrong on the next launch after a restore
/// and meaningless to a future sync layer (`design.md` D1).
 LibraryPath get libraryPath;/// The folder this document belongs to, or null when unfiled.
///
/// Retained alongside [libraryPath] because a folder carries its own
/// identity and creation date, and because a device that refused to create
/// a nested folder stores the file flat while the document still belongs to
/// the folder the user chose.
 FolderId? get folderId; bool get isFavourite; bool get isArchived;/// Whether the stored PDF is password-protected.
///
/// The password itself is never held here — it lives in secure storage.
 bool get isProtected;/// Stable iCloud resource identity, when Foundation supplied one.
///
/// This is metadata only. Local and Android documents leave it null.
 String? get cloudResourceIdentifier;/// Original path reported by iCloud for byte operations.
///
/// Usually this equals [libraryPath]. A simultaneous same-name conflict is
/// indexed under a deterministic non-overwriting display path while this
/// field retains the actual container path that Foundation must download.
 String? get cloudRelativePath;/// Whether the authoritative PDF bytes are readable on this device.
///
/// Android documents always retain the default [DocumentContentAvailability.local].
 DocumentContentAvailability get contentAvailability;/// Trash entry holding the PDF, or null while the document is active.
 TrashId? get trashId;/// UTC instant at which this document was moved to Trash.
 DateTime? get trashedAt;/// When the PDF's *bytes* last changed, in UTC and whole seconds.
///
/// Distinct from [updatedAt], which also moves on metadata-only changes
/// (rename, move, favourite, archive, restore) and drives Recent ordering.
/// Only operations that rewrite the PDF advance this, which is what lets a
/// derived thumbnail survive a move. Null for records written before the
/// field existed; consumers fall back to [createdAt] — see
/// [contentRevisionInstant].
 DateTime? get contentModifiedAt;
/// Create a copy of Document
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DocumentCopyWith<Document> get copyWith => _$DocumentCopyWithImpl<Document>(this as Document, _$identity);

  /// Serializes this Document to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as Document;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Document&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.title, _this.title) || other.title == _this.title)&&(identical(other.createdAt, _this.createdAt) || other.createdAt == _this.createdAt)&&(identical(other.updatedAt, _this.updatedAt) || other.updatedAt == _this.updatedAt)&&(identical(other.pageCount, _this.pageCount) || other.pageCount == _this.pageCount)&&(identical(other.sizeInBytes, _this.sizeInBytes) || other.sizeInBytes == _this.sizeInBytes)&&(identical(other.libraryPath, _this.libraryPath) || other.libraryPath == _this.libraryPath)&&(identical(other.folderId, _this.folderId) || other.folderId == _this.folderId)&&(identical(other.isFavourite, _this.isFavourite) || other.isFavourite == _this.isFavourite)&&(identical(other.isArchived, _this.isArchived) || other.isArchived == _this.isArchived)&&(identical(other.isProtected, _this.isProtected) || other.isProtected == _this.isProtected)&&(identical(other.cloudResourceIdentifier, _this.cloudResourceIdentifier) || other.cloudResourceIdentifier == _this.cloudResourceIdentifier)&&(identical(other.cloudRelativePath, _this.cloudRelativePath) || other.cloudRelativePath == _this.cloudRelativePath)&&(identical(other.contentAvailability, _this.contentAvailability) || other.contentAvailability == _this.contentAvailability)&&(identical(other.trashId, _this.trashId) || other.trashId == _this.trashId)&&(identical(other.trashedAt, _this.trashedAt) || other.trashedAt == _this.trashedAt)&&(identical(other.contentModifiedAt, _this.contentModifiedAt) || other.contentModifiedAt == _this.contentModifiedAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as Document;
  return Object.hash(runtimeType,_this.id,_this.title,_this.createdAt,_this.updatedAt,_this.pageCount,_this.sizeInBytes,_this.libraryPath,_this.folderId,_this.isFavourite,_this.isArchived,_this.isProtected,_this.cloudResourceIdentifier,_this.cloudRelativePath,_this.contentAvailability,_this.trashId,_this.trashedAt,_this.contentModifiedAt);
}

@override
String toString() {
  final _this = this as Document;
  return 'Document(id: ${_this.id}, title: ${_this.title}, createdAt: ${_this.createdAt}, updatedAt: ${_this.updatedAt}, pageCount: ${_this.pageCount}, sizeInBytes: ${_this.sizeInBytes}, libraryPath: ${_this.libraryPath}, folderId: ${_this.folderId}, isFavourite: ${_this.isFavourite}, isArchived: ${_this.isArchived}, isProtected: ${_this.isProtected}, cloudResourceIdentifier: ${_this.cloudResourceIdentifier}, cloudRelativePath: ${_this.cloudRelativePath}, contentAvailability: ${_this.contentAvailability}, trashId: ${_this.trashId}, trashedAt: ${_this.trashedAt}, contentModifiedAt: ${_this.contentModifiedAt})';
}


}

/// @nodoc
abstract mixin class $DocumentCopyWith<$Res>  {
  factory $DocumentCopyWith(Document value, $Res Function(Document) _then) = _$DocumentCopyWithImpl;
@useResult
$Res call({
 DocumentId id, String title, DateTime createdAt, DateTime updatedAt, int pageCount, int sizeInBytes, LibraryPath libraryPath, FolderId? folderId, bool isFavourite, bool isArchived, bool isProtected, String? cloudResourceIdentifier, String? cloudRelativePath, DocumentContentAvailability contentAvailability, TrashId? trashId, DateTime? trashedAt, DateTime? contentModifiedAt
});




}
/// @nodoc
class _$DocumentCopyWithImpl<$Res>
    implements $DocumentCopyWith<$Res> {
  _$DocumentCopyWithImpl(this._self, this._then);

  final Document _self;
  final $Res Function(Document) _then;

/// Create a copy of Document
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? title = null,Object? createdAt = null,Object? updatedAt = null,Object? pageCount = null,Object? sizeInBytes = null,Object? libraryPath = null,Object? folderId = freezed,Object? isFavourite = null,Object? isArchived = null,Object? isProtected = null,Object? cloudResourceIdentifier = freezed,Object? cloudRelativePath = freezed,Object? contentAvailability = null,Object? trashId = freezed,Object? trashedAt = freezed,Object? contentModifiedAt = freezed,}) {
  return _then(Document(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as DocumentId,title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,createdAt: null == createdAt ? _self.createdAt : createdAt // ignore: cast_nullable_to_non_nullable
as DateTime,updatedAt: null == updatedAt ? _self.updatedAt : updatedAt // ignore: cast_nullable_to_non_nullable
as DateTime,pageCount: null == pageCount ? _self.pageCount : pageCount // ignore: cast_nullable_to_non_nullable
as int,sizeInBytes: null == sizeInBytes ? _self.sizeInBytes : sizeInBytes // ignore: cast_nullable_to_non_nullable
as int,libraryPath: null == libraryPath ? _self.libraryPath : libraryPath // ignore: cast_nullable_to_non_nullable
as LibraryPath,folderId: freezed == folderId ? _self.folderId : folderId // ignore: cast_nullable_to_non_nullable
as FolderId?,isFavourite: null == isFavourite ? _self.isFavourite : isFavourite // ignore: cast_nullable_to_non_nullable
as bool,isArchived: null == isArchived ? _self.isArchived : isArchived // ignore: cast_nullable_to_non_nullable
as bool,isProtected: null == isProtected ? _self.isProtected : isProtected // ignore: cast_nullable_to_non_nullable
as bool,cloudResourceIdentifier: freezed == cloudResourceIdentifier ? _self.cloudResourceIdentifier : cloudResourceIdentifier // ignore: cast_nullable_to_non_nullable
as String?,cloudRelativePath: freezed == cloudRelativePath ? _self.cloudRelativePath : cloudRelativePath // ignore: cast_nullable_to_non_nullable
as String?,contentAvailability: null == contentAvailability ? _self.contentAvailability : contentAvailability // ignore: cast_nullable_to_non_nullable
as DocumentContentAvailability,trashId: freezed == trashId ? _self.trashId : trashId // ignore: cast_nullable_to_non_nullable
as TrashId?,trashedAt: freezed == trashedAt ? _self.trashedAt : trashedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,contentModifiedAt: freezed == contentModifiedAt ? _self.contentModifiedAt : contentModifiedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}

}


/// Adds pattern-matching-related methods to [Document].
extension DocumentPatterns on Document {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _Document value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _Document() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _Document value)  $default,){
final _that = this;
switch (_that) {
case _Document():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _Document value)?  $default,){
final _that = this;
switch (_that) {
case _Document() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( DocumentId id,  String title,  DateTime createdAt,  DateTime updatedAt,  int pageCount,  int sizeInBytes,  LibraryPath libraryPath,  FolderId? folderId,  bool isFavourite,  bool isArchived,  bool isProtected,  String? cloudResourceIdentifier,  String? cloudRelativePath,  DocumentContentAvailability contentAvailability,  TrashId? trashId,  DateTime? trashedAt,  DateTime? contentModifiedAt)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _Document() when $default != null:
return $default(_that.id,_that.title,_that.createdAt,_that.updatedAt,_that.pageCount,_that.sizeInBytes,_that.libraryPath,_that.folderId,_that.isFavourite,_that.isArchived,_that.isProtected,_that.cloudResourceIdentifier,_that.cloudRelativePath,_that.contentAvailability,_that.trashId,_that.trashedAt,_that.contentModifiedAt);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( DocumentId id,  String title,  DateTime createdAt,  DateTime updatedAt,  int pageCount,  int sizeInBytes,  LibraryPath libraryPath,  FolderId? folderId,  bool isFavourite,  bool isArchived,  bool isProtected,  String? cloudResourceIdentifier,  String? cloudRelativePath,  DocumentContentAvailability contentAvailability,  TrashId? trashId,  DateTime? trashedAt,  DateTime? contentModifiedAt)  $default,) {final _that = this;
switch (_that) {
case _Document():
return $default(_that.id,_that.title,_that.createdAt,_that.updatedAt,_that.pageCount,_that.sizeInBytes,_that.libraryPath,_that.folderId,_that.isFavourite,_that.isArchived,_that.isProtected,_that.cloudResourceIdentifier,_that.cloudRelativePath,_that.contentAvailability,_that.trashId,_that.trashedAt,_that.contentModifiedAt);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( DocumentId id,  String title,  DateTime createdAt,  DateTime updatedAt,  int pageCount,  int sizeInBytes,  LibraryPath libraryPath,  FolderId? folderId,  bool isFavourite,  bool isArchived,  bool isProtected,  String? cloudResourceIdentifier,  String? cloudRelativePath,  DocumentContentAvailability contentAvailability,  TrashId? trashId,  DateTime? trashedAt,  DateTime? contentModifiedAt)?  $default,) {final _that = this;
switch (_that) {
case _Document() when $default != null:
return $default(_that.id,_that.title,_that.createdAt,_that.updatedAt,_that.pageCount,_that.sizeInBytes,_that.libraryPath,_that.folderId,_that.isFavourite,_that.isArchived,_that.isProtected,_that.cloudResourceIdentifier,_that.cloudRelativePath,_that.contentAvailability,_that.trashId,_that.trashedAt,_that.contentModifiedAt);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _Document extends Document {
  const _Document({required this.id, required this.title, required this.createdAt, required this.updatedAt, required this.pageCount, required this.sizeInBytes, required this.libraryPath, this.folderId, this.isFavourite = false, this.isArchived = false, this.isProtected = false, this.cloudResourceIdentifier, this.cloudRelativePath, this.contentAvailability = DocumentContentAvailability.local, this.trashId, this.trashedAt, this.contentModifiedAt}): super._();
  factory _Document.fromJson(Map<String, dynamic> json) => _$DocumentFromJson(json);

@override final  DocumentId id;
@override final  String title;
@override final  DateTime createdAt;
@override final  DateTime updatedAt;
/// Number of pages in the document. Always at least one.
@override final  int pageCount;
/// Size of the stored PDF in bytes.
@override final  int sizeInBytes;
/// Where the PDF lives, relative to the library folder.
///
/// A library-relative address rather than a device path: the same document
/// resolves to a real file on iOS and to a MediaStore item on Android, and
/// a stored absolute path would be wrong on the next launch after a restore
/// and meaningless to a future sync layer (`design.md` D1).
@override final  LibraryPath libraryPath;
/// The folder this document belongs to, or null when unfiled.
///
/// Retained alongside [libraryPath] because a folder carries its own
/// identity and creation date, and because a device that refused to create
/// a nested folder stores the file flat while the document still belongs to
/// the folder the user chose.
@override final  FolderId? folderId;
@override@JsonKey() final  bool isFavourite;
@override@JsonKey() final  bool isArchived;
/// Whether the stored PDF is password-protected.
///
/// The password itself is never held here — it lives in secure storage.
@override@JsonKey() final  bool isProtected;
/// Stable iCloud resource identity, when Foundation supplied one.
///
/// This is metadata only. Local and Android documents leave it null.
@override final  String? cloudResourceIdentifier;
/// Original path reported by iCloud for byte operations.
///
/// Usually this equals [libraryPath]. A simultaneous same-name conflict is
/// indexed under a deterministic non-overwriting display path while this
/// field retains the actual container path that Foundation must download.
@override final  String? cloudRelativePath;
/// Whether the authoritative PDF bytes are readable on this device.
///
/// Android documents always retain the default [DocumentContentAvailability.local].
@override@JsonKey() final  DocumentContentAvailability contentAvailability;
/// Trash entry holding the PDF, or null while the document is active.
@override final  TrashId? trashId;
/// UTC instant at which this document was moved to Trash.
@override final  DateTime? trashedAt;
/// When the PDF's *bytes* last changed, in UTC and whole seconds.
///
/// Distinct from [updatedAt], which also moves on metadata-only changes
/// (rename, move, favourite, archive, restore) and drives Recent ordering.
/// Only operations that rewrite the PDF advance this, which is what lets a
/// derived thumbnail survive a move. Null for records written before the
/// field existed; consumers fall back to [createdAt] — see
/// [contentRevisionInstant].
@override final  DateTime? contentModifiedAt;

/// Create a copy of Document
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$DocumentCopyWith<_Document> get copyWith => __$DocumentCopyWithImpl<_Document>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$DocumentToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _Document&&(identical(other.id, id) || other.id == id)&&(identical(other.title, title) || other.title == title)&&(identical(other.createdAt, createdAt) || other.createdAt == createdAt)&&(identical(other.updatedAt, updatedAt) || other.updatedAt == updatedAt)&&(identical(other.pageCount, pageCount) || other.pageCount == pageCount)&&(identical(other.sizeInBytes, sizeInBytes) || other.sizeInBytes == sizeInBytes)&&(identical(other.libraryPath, libraryPath) || other.libraryPath == libraryPath)&&(identical(other.folderId, folderId) || other.folderId == folderId)&&(identical(other.isFavourite, isFavourite) || other.isFavourite == isFavourite)&&(identical(other.isArchived, isArchived) || other.isArchived == isArchived)&&(identical(other.isProtected, isProtected) || other.isProtected == isProtected)&&(identical(other.cloudResourceIdentifier, cloudResourceIdentifier) || other.cloudResourceIdentifier == cloudResourceIdentifier)&&(identical(other.cloudRelativePath, cloudRelativePath) || other.cloudRelativePath == cloudRelativePath)&&(identical(other.contentAvailability, contentAvailability) || other.contentAvailability == contentAvailability)&&(identical(other.trashId, trashId) || other.trashId == trashId)&&(identical(other.trashedAt, trashedAt) || other.trashedAt == trashedAt)&&(identical(other.contentModifiedAt, contentModifiedAt) || other.contentModifiedAt == contentModifiedAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,title,createdAt,updatedAt,pageCount,sizeInBytes,libraryPath,folderId,isFavourite,isArchived,isProtected,cloudResourceIdentifier,cloudRelativePath,contentAvailability,trashId,trashedAt,contentModifiedAt);
}

@override
String toString() {
    return 'Document(id: $id, title: $title, createdAt: $createdAt, updatedAt: $updatedAt, pageCount: $pageCount, sizeInBytes: $sizeInBytes, libraryPath: $libraryPath, folderId: $folderId, isFavourite: $isFavourite, isArchived: $isArchived, isProtected: $isProtected, cloudResourceIdentifier: $cloudResourceIdentifier, cloudRelativePath: $cloudRelativePath, contentAvailability: $contentAvailability, trashId: $trashId, trashedAt: $trashedAt, contentModifiedAt: $contentModifiedAt)';
}


}

/// @nodoc
abstract mixin class _$DocumentCopyWith<$Res> implements $DocumentCopyWith<$Res> {
  factory _$DocumentCopyWith(_Document value, $Res Function(_Document) _then) = __$DocumentCopyWithImpl;
@override @useResult
$Res call({
 DocumentId id, String title, DateTime createdAt, DateTime updatedAt, int pageCount, int sizeInBytes, LibraryPath libraryPath, FolderId? folderId, bool isFavourite, bool isArchived, bool isProtected, String? cloudResourceIdentifier, String? cloudRelativePath, DocumentContentAvailability contentAvailability, TrashId? trashId, DateTime? trashedAt, DateTime? contentModifiedAt
});




}
/// @nodoc
class __$DocumentCopyWithImpl<$Res>
    implements _$DocumentCopyWith<$Res> {
  __$DocumentCopyWithImpl(this._self, this._then);

  final _Document _self;
  final $Res Function(_Document) _then;

/// Create a copy of Document
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? title = null,Object? createdAt = null,Object? updatedAt = null,Object? pageCount = null,Object? sizeInBytes = null,Object? libraryPath = null,Object? folderId = freezed,Object? isFavourite = null,Object? isArchived = null,Object? isProtected = null,Object? cloudResourceIdentifier = freezed,Object? cloudRelativePath = freezed,Object? contentAvailability = null,Object? trashId = freezed,Object? trashedAt = freezed,Object? contentModifiedAt = freezed,}) {
  return _then(_Document(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as DocumentId,title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,createdAt: null == createdAt ? _self.createdAt : createdAt // ignore: cast_nullable_to_non_nullable
as DateTime,updatedAt: null == updatedAt ? _self.updatedAt : updatedAt // ignore: cast_nullable_to_non_nullable
as DateTime,pageCount: null == pageCount ? _self.pageCount : pageCount // ignore: cast_nullable_to_non_nullable
as int,sizeInBytes: null == sizeInBytes ? _self.sizeInBytes : sizeInBytes // ignore: cast_nullable_to_non_nullable
as int,libraryPath: null == libraryPath ? _self.libraryPath : libraryPath // ignore: cast_nullable_to_non_nullable
as LibraryPath,folderId: freezed == folderId ? _self.folderId : folderId // ignore: cast_nullable_to_non_nullable
as FolderId?,isFavourite: null == isFavourite ? _self.isFavourite : isFavourite // ignore: cast_nullable_to_non_nullable
as bool,isArchived: null == isArchived ? _self.isArchived : isArchived // ignore: cast_nullable_to_non_nullable
as bool,isProtected: null == isProtected ? _self.isProtected : isProtected // ignore: cast_nullable_to_non_nullable
as bool,cloudResourceIdentifier: freezed == cloudResourceIdentifier ? _self.cloudResourceIdentifier : cloudResourceIdentifier // ignore: cast_nullable_to_non_nullable
as String?,cloudRelativePath: freezed == cloudRelativePath ? _self.cloudRelativePath : cloudRelativePath // ignore: cast_nullable_to_non_nullable
as String?,contentAvailability: null == contentAvailability ? _self.contentAvailability : contentAvailability // ignore: cast_nullable_to_non_nullable
as DocumentContentAvailability,trashId: freezed == trashId ? _self.trashId : trashId // ignore: cast_nullable_to_non_nullable
as TrashId?,trashedAt: freezed == trashedAt ? _self.trashedAt : trashedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,contentModifiedAt: freezed == contentModifiedAt ? _self.contentModifiedAt : contentModifiedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}


}


/// @nodoc
mixin _$Folder {

 FolderId get id; String get name; DateTime get createdAt;/// The folder's path relative to the library root, e.g. `Invoices/2026`.
///
/// Folders are real directories in the user-visible library folder, so a
/// folder needs an address as well as a name — two folders called `2026`
/// under different parents are different folders.
 String get relativePath;/// Number of non-archived documents the folder currently contains.
///
/// Computed at read time rather than stored, so it cannot drift out of
/// sync with the documents themselves.
 int get documentCount;/// Trash entry holding this folder tree, or null while active.
 TrashId? get trashId;/// UTC instant at which this folder moved to Trash.
 DateTime? get trashedAt;
/// Create a copy of Folder
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$FolderCopyWith<Folder> get copyWith => _$FolderCopyWithImpl<Folder>(this as Folder, _$identity);

  /// Serializes this Folder to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as Folder;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Folder&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.name, _this.name) || other.name == _this.name)&&(identical(other.createdAt, _this.createdAt) || other.createdAt == _this.createdAt)&&(identical(other.relativePath, _this.relativePath) || other.relativePath == _this.relativePath)&&(identical(other.documentCount, _this.documentCount) || other.documentCount == _this.documentCount)&&(identical(other.trashId, _this.trashId) || other.trashId == _this.trashId)&&(identical(other.trashedAt, _this.trashedAt) || other.trashedAt == _this.trashedAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as Folder;
  return Object.hash(runtimeType,_this.id,_this.name,_this.createdAt,_this.relativePath,_this.documentCount,_this.trashId,_this.trashedAt);
}

@override
String toString() {
  final _this = this as Folder;
  return 'Folder(id: ${_this.id}, name: ${_this.name}, createdAt: ${_this.createdAt}, relativePath: ${_this.relativePath}, documentCount: ${_this.documentCount}, trashId: ${_this.trashId}, trashedAt: ${_this.trashedAt})';
}


}

/// @nodoc
abstract mixin class $FolderCopyWith<$Res>  {
  factory $FolderCopyWith(Folder value, $Res Function(Folder) _then) = _$FolderCopyWithImpl;
@useResult
$Res call({
 FolderId id, String name, DateTime createdAt, String relativePath, int documentCount, TrashId? trashId, DateTime? trashedAt
});




}
/// @nodoc
class _$FolderCopyWithImpl<$Res>
    implements $FolderCopyWith<$Res> {
  _$FolderCopyWithImpl(this._self, this._then);

  final Folder _self;
  final $Res Function(Folder) _then;

/// Create a copy of Folder
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? name = null,Object? createdAt = null,Object? relativePath = null,Object? documentCount = null,Object? trashId = freezed,Object? trashedAt = freezed,}) {
  return _then(Folder(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as FolderId,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,createdAt: null == createdAt ? _self.createdAt : createdAt // ignore: cast_nullable_to_non_nullable
as DateTime,relativePath: null == relativePath ? _self.relativePath : relativePath // ignore: cast_nullable_to_non_nullable
as String,documentCount: null == documentCount ? _self.documentCount : documentCount // ignore: cast_nullable_to_non_nullable
as int,trashId: freezed == trashId ? _self.trashId : trashId // ignore: cast_nullable_to_non_nullable
as TrashId?,trashedAt: freezed == trashedAt ? _self.trashedAt : trashedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}

}


/// Adds pattern-matching-related methods to [Folder].
extension FolderPatterns on Folder {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _Folder value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _Folder() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _Folder value)  $default,){
final _that = this;
switch (_that) {
case _Folder():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _Folder value)?  $default,){
final _that = this;
switch (_that) {
case _Folder() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( FolderId id,  String name,  DateTime createdAt,  String relativePath,  int documentCount,  TrashId? trashId,  DateTime? trashedAt)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _Folder() when $default != null:
return $default(_that.id,_that.name,_that.createdAt,_that.relativePath,_that.documentCount,_that.trashId,_that.trashedAt);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( FolderId id,  String name,  DateTime createdAt,  String relativePath,  int documentCount,  TrashId? trashId,  DateTime? trashedAt)  $default,) {final _that = this;
switch (_that) {
case _Folder():
return $default(_that.id,_that.name,_that.createdAt,_that.relativePath,_that.documentCount,_that.trashId,_that.trashedAt);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( FolderId id,  String name,  DateTime createdAt,  String relativePath,  int documentCount,  TrashId? trashId,  DateTime? trashedAt)?  $default,) {final _that = this;
switch (_that) {
case _Folder() when $default != null:
return $default(_that.id,_that.name,_that.createdAt,_that.relativePath,_that.documentCount,_that.trashId,_that.trashedAt);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _Folder extends Folder {
  const _Folder({required this.id, required this.name, required this.createdAt, this.relativePath = '', this.documentCount = 0, this.trashId, this.trashedAt}): super._();
  factory _Folder.fromJson(Map<String, dynamic> json) => _$FolderFromJson(json);

@override final  FolderId id;
@override final  String name;
@override final  DateTime createdAt;
/// The folder's path relative to the library root, e.g. `Invoices/2026`.
///
/// Folders are real directories in the user-visible library folder, so a
/// folder needs an address as well as a name — two folders called `2026`
/// under different parents are different folders.
@override@JsonKey() final  String relativePath;
/// Number of non-archived documents the folder currently contains.
///
/// Computed at read time rather than stored, so it cannot drift out of
/// sync with the documents themselves.
@override@JsonKey() final  int documentCount;
/// Trash entry holding this folder tree, or null while active.
@override final  TrashId? trashId;
/// UTC instant at which this folder moved to Trash.
@override final  DateTime? trashedAt;

/// Create a copy of Folder
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$FolderCopyWith<_Folder> get copyWith => __$FolderCopyWithImpl<_Folder>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$FolderToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _Folder&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.createdAt, createdAt) || other.createdAt == createdAt)&&(identical(other.relativePath, relativePath) || other.relativePath == relativePath)&&(identical(other.documentCount, documentCount) || other.documentCount == documentCount)&&(identical(other.trashId, trashId) || other.trashId == trashId)&&(identical(other.trashedAt, trashedAt) || other.trashedAt == trashedAt));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,name,createdAt,relativePath,documentCount,trashId,trashedAt);
}

@override
String toString() {
    return 'Folder(id: $id, name: $name, createdAt: $createdAt, relativePath: $relativePath, documentCount: $documentCount, trashId: $trashId, trashedAt: $trashedAt)';
}


}

/// @nodoc
abstract mixin class _$FolderCopyWith<$Res> implements $FolderCopyWith<$Res> {
  factory _$FolderCopyWith(_Folder value, $Res Function(_Folder) _then) = __$FolderCopyWithImpl;
@override @useResult
$Res call({
 FolderId id, String name, DateTime createdAt, String relativePath, int documentCount, TrashId? trashId, DateTime? trashedAt
});




}
/// @nodoc
class __$FolderCopyWithImpl<$Res>
    implements _$FolderCopyWith<$Res> {
  __$FolderCopyWithImpl(this._self, this._then);

  final _Folder _self;
  final $Res Function(_Folder) _then;

/// Create a copy of Folder
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? name = null,Object? createdAt = null,Object? relativePath = null,Object? documentCount = null,Object? trashId = freezed,Object? trashedAt = freezed,}) {
  return _then(_Folder(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as FolderId,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,createdAt: null == createdAt ? _self.createdAt : createdAt // ignore: cast_nullable_to_non_nullable
as DateTime,relativePath: null == relativePath ? _self.relativePath : relativePath // ignore: cast_nullable_to_non_nullable
as String,documentCount: null == documentCount ? _self.documentCount : documentCount // ignore: cast_nullable_to_non_nullable
as int,trashId: freezed == trashId ? _self.trashId : trashId // ignore: cast_nullable_to_non_nullable
as TrashId?,trashedAt: freezed == trashedAt ? _self.trashedAt : trashedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,
  ));
}


}


/// @nodoc
mixin _$StorageSummary {

/// Total bytes used by stored PDFs, page images and thumbnails.
 int get totalBytes;/// Number of stored documents, including archived ones.
 int get documentCount;
/// Create a copy of StorageSummary
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$StorageSummaryCopyWith<StorageSummary> get copyWith => _$StorageSummaryCopyWithImpl<StorageSummary>(this as StorageSummary, _$identity);

  /// Serializes this StorageSummary to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as StorageSummary;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is StorageSummary&&(identical(other.totalBytes, _this.totalBytes) || other.totalBytes == _this.totalBytes)&&(identical(other.documentCount, _this.documentCount) || other.documentCount == _this.documentCount));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as StorageSummary;
  return Object.hash(runtimeType,_this.totalBytes,_this.documentCount);
}

@override
String toString() {
  final _this = this as StorageSummary;
  return 'StorageSummary(totalBytes: ${_this.totalBytes}, documentCount: ${_this.documentCount})';
}


}

/// @nodoc
abstract mixin class $StorageSummaryCopyWith<$Res>  {
  factory $StorageSummaryCopyWith(StorageSummary value, $Res Function(StorageSummary) _then) = _$StorageSummaryCopyWithImpl;
@useResult
$Res call({
 int totalBytes, int documentCount
});




}
/// @nodoc
class _$StorageSummaryCopyWithImpl<$Res>
    implements $StorageSummaryCopyWith<$Res> {
  _$StorageSummaryCopyWithImpl(this._self, this._then);

  final StorageSummary _self;
  final $Res Function(StorageSummary) _then;

/// Create a copy of StorageSummary
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? totalBytes = null,Object? documentCount = null,}) {
  return _then(StorageSummary(
totalBytes: null == totalBytes ? _self.totalBytes : totalBytes // ignore: cast_nullable_to_non_nullable
as int,documentCount: null == documentCount ? _self.documentCount : documentCount // ignore: cast_nullable_to_non_nullable
as int,
  ));
}

}


/// Adds pattern-matching-related methods to [StorageSummary].
extension StorageSummaryPatterns on StorageSummary {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _StorageSummary value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _StorageSummary() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _StorageSummary value)  $default,){
final _that = this;
switch (_that) {
case _StorageSummary():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _StorageSummary value)?  $default,){
final _that = this;
switch (_that) {
case _StorageSummary() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( int totalBytes,  int documentCount)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _StorageSummary() when $default != null:
return $default(_that.totalBytes,_that.documentCount);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( int totalBytes,  int documentCount)  $default,) {final _that = this;
switch (_that) {
case _StorageSummary():
return $default(_that.totalBytes,_that.documentCount);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( int totalBytes,  int documentCount)?  $default,) {final _that = this;
switch (_that) {
case _StorageSummary() when $default != null:
return $default(_that.totalBytes,_that.documentCount);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _StorageSummary extends StorageSummary {
  const _StorageSummary({required this.totalBytes, required this.documentCount}): super._();
  factory _StorageSummary.fromJson(Map<String, dynamic> json) => _$StorageSummaryFromJson(json);

/// Total bytes used by stored PDFs, page images and thumbnails.
@override final  int totalBytes;
/// Number of stored documents, including archived ones.
@override final  int documentCount;

/// Create a copy of StorageSummary
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$StorageSummaryCopyWith<_StorageSummary> get copyWith => __$StorageSummaryCopyWithImpl<_StorageSummary>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$StorageSummaryToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _StorageSummary&&(identical(other.totalBytes, totalBytes) || other.totalBytes == totalBytes)&&(identical(other.documentCount, documentCount) || other.documentCount == documentCount));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,totalBytes,documentCount);
}

@override
String toString() {
    return 'StorageSummary(totalBytes: $totalBytes, documentCount: $documentCount)';
}


}

/// @nodoc
abstract mixin class _$StorageSummaryCopyWith<$Res> implements $StorageSummaryCopyWith<$Res> {
  factory _$StorageSummaryCopyWith(_StorageSummary value, $Res Function(_StorageSummary) _then) = __$StorageSummaryCopyWithImpl;
@override @useResult
$Res call({
 int totalBytes, int documentCount
});




}
/// @nodoc
class __$StorageSummaryCopyWithImpl<$Res>
    implements _$StorageSummaryCopyWith<$Res> {
  __$StorageSummaryCopyWithImpl(this._self, this._then);

  final _StorageSummary _self;
  final $Res Function(_StorageSummary) _then;

/// Create a copy of StorageSummary
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? totalBytes = null,Object? documentCount = null,}) {
  return _then(_StorageSummary(
totalBytes: null == totalBytes ? _self.totalBytes : totalBytes // ignore: cast_nullable_to_non_nullable
as int,documentCount: null == documentCount ? _self.documentCount : documentCount // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

// dart format on
