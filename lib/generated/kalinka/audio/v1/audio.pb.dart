// This is a generated file - do not edit.
//
// Generated from kalinka/audio/v1/audio.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

class AudioFormat extends $pb.GeneratedMessage {
  factory AudioFormat({
    $core.int? sampleRateHz,
    $core.int? channels,
    $core.int? bitsPerSample,
    $core.String? sampleFormat,
  }) {
    final result = create();
    if (sampleRateHz != null) result.sampleRateHz = sampleRateHz;
    if (channels != null) result.channels = channels;
    if (bitsPerSample != null) result.bitsPerSample = bitsPerSample;
    if (sampleFormat != null) result.sampleFormat = sampleFormat;
    return result;
  }

  AudioFormat._();

  factory AudioFormat.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory AudioFormat.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'AudioFormat',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'kalinka.audio.v1'),
      createEmptyInstance: create)
    ..aI(1, _omitFieldNames ? '' : 'sampleRateHz',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(2, _omitFieldNames ? '' : 'channels', fieldType: $pb.PbFieldType.OU3)
    ..aI(3, _omitFieldNames ? '' : 'bitsPerSample',
        fieldType: $pb.PbFieldType.OU3)
    ..aOS(4, _omitFieldNames ? '' : 'sampleFormat')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AudioFormat clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AudioFormat copyWith(void Function(AudioFormat) updates) =>
      super.copyWith((message) => updates(message as AudioFormat))
          as AudioFormat;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static AudioFormat create() => AudioFormat._();
  @$core.override
  AudioFormat createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static AudioFormat getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<AudioFormat>(create);
  static AudioFormat? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get sampleRateHz => $_getIZ(0);
  @$pb.TagNumber(1)
  set sampleRateHz($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSampleRateHz() => $_has(0);
  @$pb.TagNumber(1)
  void clearSampleRateHz() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get channels => $_getIZ(1);
  @$pb.TagNumber(2)
  set channels($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasChannels() => $_has(1);
  @$pb.TagNumber(2)
  void clearChannels() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get bitsPerSample => $_getIZ(2);
  @$pb.TagNumber(3)
  set bitsPerSample($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasBitsPerSample() => $_has(2);
  @$pb.TagNumber(3)
  void clearBitsPerSample() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get sampleFormat => $_getSZ(3);
  @$pb.TagNumber(4)
  set sampleFormat($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasSampleFormat() => $_has(3);
  @$pb.TagNumber(4)
  void clearSampleFormat() => $_clearField(4);
}

/// A track in a seekable image. Both boundaries count decoded sample frames.
class FrameRange extends $pb.GeneratedMessage {
  factory FrameRange({
    $fixnum.Int64? startFrame,
    $fixnum.Int64? endFrame,
    $core.int? sampleRateHz,
  }) {
    final result = create();
    if (startFrame != null) result.startFrame = startFrame;
    if (endFrame != null) result.endFrame = endFrame;
    if (sampleRateHz != null) result.sampleRateHz = sampleRateHz;
    return result;
  }

  FrameRange._();

  factory FrameRange.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory FrameRange.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FrameRange',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'kalinka.audio.v1'),
      createEmptyInstance: create)
    ..a<$fixnum.Int64>(
        1, _omitFieldNames ? '' : 'startFrame', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$fixnum.Int64>(
        2, _omitFieldNames ? '' : 'endFrame', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..aI(3, _omitFieldNames ? '' : 'sampleRateHz',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FrameRange clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FrameRange copyWith(void Function(FrameRange) updates) =>
      super.copyWith((message) => updates(message as FrameRange)) as FrameRange;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static FrameRange create() => FrameRange._();
  @$core.override
  FrameRange createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static FrameRange getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FrameRange>(create);
  static FrameRange? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get startFrame => $_getI64(0);
  @$pb.TagNumber(1)
  set startFrame($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasStartFrame() => $_has(0);
  @$pb.TagNumber(1)
  void clearStartFrame() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get endFrame => $_getI64(1);
  @$pb.TagNumber(2)
  set endFrame($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasEndFrame() => $_has(1);
  @$pb.TagNumber(2)
  void clearEndFrame() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get sampleRateHz => $_getIZ(2);
  @$pb.TagNumber(3)
  set sampleRateHz($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSampleRateHz() => $_has(2);
  @$pb.TagNumber(3)
  void clearSampleRateHz() => $_clearField(3);
}

/// One step the decoded samples are taken through on their way out.
class SignalStep extends $pb.GeneratedMessage {
  factory SignalStep({
    $core.String? kind,
    $core.String? name,
    $core.String? summary,
    $core.bool? bitPerfect,
  }) {
    final result = create();
    if (kind != null) result.kind = kind;
    if (name != null) result.name = name;
    if (summary != null) result.summary = summary;
    if (bitPerfect != null) result.bitPerfect = bitPerfect;
    return result;
  }

  SignalStep._();

  factory SignalStep.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory SignalStep.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SignalStep',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'kalinka.audio.v1'),
      createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'kind')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..aOS(3, _omitFieldNames ? '' : 'summary')
    ..aOB(4, _omitFieldNames ? '' : 'bitPerfect')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignalStep clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignalStep copyWith(void Function(SignalStep) updates) =>
      super.copyWith((message) => updates(message as SignalStep)) as SignalStep;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static SignalStep create() => SignalStep._();
  @$core.override
  SignalStep createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static SignalStep getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SignalStep>(create);
  static SignalStep? _defaultInstance;

  /// Stable, for a client to key on: "dsd_to_pcm", "resample", "dither".
  @$pb.TagNumber(1)
  $core.String get kind => $_getSZ(0);
  @$pb.TagNumber(1)
  set kind($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasKind() => $_has(0);
  @$pb.TagNumber(1)
  void clearKind() => $_clearField(1);

  /// For a listener: "DSD to PCM".
  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  /// How it is set, for a listener: "DSD64 to 176.4 kHz, 30 kHz filter".
  @$pb.TagNumber(3)
  $core.String get summary => $_getSZ(2);
  @$pb.TagNumber(3)
  set summary($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSummary() => $_has(2);
  @$pb.TagNumber(3)
  void clearSummary() => $_clearField(3);

  /// Every sample leaves the step with the value it came in with, at most
  /// zero-padded into a wider integer container. Unset means it alters them,
  /// as every step from a renderer older than the field does.
  @$pb.TagNumber(4)
  $core.bool get bitPerfect => $_getBF(3);
  @$pb.TagNumber(4)
  set bitPerfect($core.bool value) => $_setBool(3, value);
  @$pb.TagNumber(4)
  $core.bool hasBitPerfect() => $_has(3);
  @$pb.TagNumber(4)
  void clearBitPerfect() => $_clearField(4);
}

/// What is done to the samples after the decoder, in order: every format change
/// and every computation, a renderer's software volume included. A path whose
/// steps are all bit_perfect puts out what was decoded.
class SignalPath extends $pb.GeneratedMessage {
  factory SignalPath({
    $core.Iterable<SignalStep>? steps,
    $core.double? latencyMs,
  }) {
    final result = create();
    if (steps != null) result.steps.addAll(steps);
    if (latencyMs != null) result.latencyMs = latencyMs;
    return result;
  }

  SignalPath._();

  factory SignalPath.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory SignalPath.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SignalPath',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'kalinka.audio.v1'),
      createEmptyInstance: create)
    ..pPM<SignalStep>(1, _omitFieldNames ? '' : 'steps',
        subBuilder: SignalStep.create)
    ..aD(2, _omitFieldNames ? '' : 'latencyMs')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignalPath clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SignalPath copyWith(void Function(SignalPath) updates) =>
      super.copyWith((message) => updates(message as SignalPath)) as SignalPath;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static SignalPath create() => SignalPath._();
  @$core.override
  SignalPath createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static SignalPath getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SignalPath>(create);
  static SignalPath? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<SignalStep> get steps => $_getList(0);

  /// Audio the processing holds back ahead of what is heard, in milliseconds.
  /// Zero from a transcoder, whose output starts where the track does.
  @$pb.TagNumber(2)
  $core.double get latencyMs => $_getN(1);
  @$pb.TagNumber(2)
  set latencyMs($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasLatencyMs() => $_has(1);
  @$pb.TagNumber(2)
  void clearLatencyMs() => $_clearField(2);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
