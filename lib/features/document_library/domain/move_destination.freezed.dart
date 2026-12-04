// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'move_destination.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$MoveDestination {

/// Folder segments from the library root.
 List<String> get folders;/// Why this destination cannot be chosen, or null when it can.
 FolderMoveRefusal? get refusal;
/// Create a copy of MoveDestination
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$MoveDestinationCopyWith<MoveDestination> get copyWith => _$MoveDestinationCopyWithImpl<MoveDestination>(this as MoveDestination, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as MoveDestination;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is MoveDestination&&const DeepCollectionEquality().equals(other.folders, _this.folders)&&(identical(other.refusal, _this.refusal) || other.refusal == _this.refusal));
}


@override
int get hashCode {
  final _this = this as MoveDestination;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.folders),_this.refusal);
}

@override
String toString() {
  final _this = this as MoveDestination;
  return 'MoveDestination(folders: ${_this.folders}, refusal: ${_this.refusal})';
}


}

/// @nodoc
abstract mixin class $MoveDestinationCopyWith<$Res>  {
  factory $MoveDestinationCopyWith(MoveDestination value, $Res Function(MoveDestination) _then) = _$MoveDestinationCopyWithImpl;
@useResult
$Res call({
 List<String> folders, FolderMoveRefusal? refusal
});




}
/// @nodoc
class _$MoveDestinationCopyWithImpl<$Res>
    implements $MoveDestinationCopyWith<$Res> {
  _$MoveDestinationCopyWithImpl(this._self, this._then);

  final MoveDestination _self;
  final $Res Function(MoveDestination) _then;

/// Create a copy of MoveDestination
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? folders = null,Object? refusal = freezed,}) {
  return _then(MoveDestination(
folders: null == folders ? _self.folders : folders // ignore: cast_nullable_to_non_nullable
as List<String>,refusal: freezed == refusal ? _self.refusal : refusal // ignore: cast_nullable_to_non_nullable
as FolderMoveRefusal?,
  ));
}

}


/// Adds pattern-matching-related methods to [MoveDestination].
extension MoveDestinationPatterns on MoveDestination {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _MoveDestination value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _MoveDestination() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _MoveDestination value)  $default,){
final _that = this;
switch (_that) {
case _MoveDestination():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _MoveDestination value)?  $default,){
final _that = this;
switch (_that) {
case _MoveDestination() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( List<String> folders,  FolderMoveRefusal? refusal)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _MoveDestination() when $default != null:
return $default(_that.folders,_that.refusal);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( List<String> folders,  FolderMoveRefusal? refusal)  $default,) {final _that = this;
switch (_that) {
case _MoveDestination():
return $default(_that.folders,_that.refusal);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( List<String> folders,  FolderMoveRefusal? refusal)?  $default,) {final _that = this;
switch (_that) {
case _MoveDestination() when $default != null:
return $default(_that.folders,_that.refusal);case _:
  return null;

}
}

}

/// @nodoc


class _MoveDestination extends MoveDestination {
  const _MoveDestination({required  List<String> folders, this.refusal}): _folders = folders,super._();
  

/// Folder segments from the library root.
 final  List<String> _folders;
/// Folder segments from the library root.
@override List<String> get folders {
  if (_folders is EqualUnmodifiableListView) return _folders;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_folders);
}

/// Why this destination cannot be chosen, or null when it can.
@override final  FolderMoveRefusal? refusal;

/// Create a copy of MoveDestination
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$MoveDestinationCopyWith<_MoveDestination> get copyWith => __$MoveDestinationCopyWithImpl<_MoveDestination>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _MoveDestination&&const DeepCollectionEquality().equals(other.folders, _folders)&&(identical(other.refusal, refusal) || other.refusal == refusal));
}


@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(_folders),refusal);
}

@override
String toString() {
    return 'MoveDestination(folders: $folders, refusal: $refusal)';
}


}

/// @nodoc
abstract mixin class _$MoveDestinationCopyWith<$Res> implements $MoveDestinationCopyWith<$Res> {
  factory _$MoveDestinationCopyWith(_MoveDestination value, $Res Function(_MoveDestination) _then) = __$MoveDestinationCopyWithImpl;
@override @useResult
$Res call({
 List<String> folders, FolderMoveRefusal? refusal
});




}
/// @nodoc
class __$MoveDestinationCopyWithImpl<$Res>
    implements _$MoveDestinationCopyWith<$Res> {
  __$MoveDestinationCopyWithImpl(this._self, this._then);

  final _MoveDestination _self;
  final $Res Function(_MoveDestination) _then;

/// Create a copy of MoveDestination
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? folders = null,Object? refusal = freezed,}) {
  return _then(_MoveDestination(
folders: null == folders ? _self._folders : folders // ignore: cast_nullable_to_non_nullable
as List<String>,refusal: freezed == refusal ? _self.refusal : refusal // ignore: cast_nullable_to_non_nullable
as FolderMoveRefusal?,
  ));
}


}

// dart format on
