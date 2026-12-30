#import "SvoiPixelTurn.h"

#import <VideoToolbox/VideoToolbox.h>

@implementation SvoiPixelTurn {
  // VTPixelRotationSessionRef: тип есть только в новых системах.
  CFTypeRef _session;
  NSInteger _sessionDegrees;
  CVPixelBufferPoolRef _pool;
  size_t _width;
  size_t _height;
  OSType _format;
}

- (void)dealloc {
  [self dropSession];
  if (_pool) {
    CVPixelBufferPoolRelease(_pool);
  }
}

- (void)dropSession {
  if (!_session) {
    return;
  }
  if (@available(iOS 16.0, macOS 13.0, *)) {
    VTPixelRotationSessionInvalidate((VTPixelRotationSessionRef)_session);
  }
  CFRelease(_session);
  _session = NULL;
}

- (CVPixelBufferRef)newTurned:(CVPixelBufferRef)source degrees:(NSInteger)degrees {
  if (!source) {
    return NULL;
  }
  const OSType format = CVPixelBufferGetPixelFormatType(source);
  // Другие форматы Flutter напрямую не рисует.
  if (format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
      format != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
    return NULL;
  }
  // Видеочип читает только общую память.
  if (!CVPixelBufferGetIOSurface(source)) {
    return NULL;
  }
  if (degrees == 0) {
    return CVPixelBufferRetain(source);
  }
  if (@available(iOS 16.0, macOS 13.0, *)) {
    CFStringRef turn = degrees == 90    ? kVTRotation_CW90
                       : degrees == 180 ? kVTRotation_180
                       : degrees == 270 ? kVTRotation_CCW90
                                        : NULL;
    if (!turn) {
      return NULL;
    }
    if (!_session || _sessionDegrees != degrees) {
      [self dropSession];
      VTPixelRotationSessionRef session = NULL;
      if (VTPixelRotationSessionCreate(kCFAllocatorDefault, &session) != noErr || !session) {
        return NULL;
      }
      _session = session;
      _sessionDegrees = degrees;
      if (VTSessionSetProperty(session, kVTPixelRotationPropertyKey_Rotation, turn) != noErr) {
        [self dropSession];
        return NULL;
      }
    }
    const BOOL side = degrees != 180;
    const size_t width = side ? CVPixelBufferGetHeight(source) : CVPixelBufferGetWidth(source);
    const size_t height = side ? CVPixelBufferGetWidth(source) : CVPixelBufferGetHeight(source);
    if (!_pool || width != _width || height != _height || format != _format) {
      if (_pool) {
        CVPixelBufferPoolRelease(_pool);
        _pool = NULL;
      }
      NSDictionary* wanted = @{
        (id)kCVPixelBufferPixelFormatTypeKey : @(format),
        (id)kCVPixelBufferWidthKey : @(width),
        (id)kCVPixelBufferHeightKey : @(height),
        (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
        (id)kCVPixelBufferMetalCompatibilityKey : @YES,
      };
      if (CVPixelBufferPoolCreate(kCFAllocatorDefault, NULL, (__bridge CFDictionaryRef)wanted,
                                  &_pool) != kCVReturnSuccess) {
        _pool = NULL;
        return NULL;
      }
      _width = width;
      _height = height;
      _format = format;
    }
    CVPixelBufferRef turned = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, _pool, &turned) !=
            kCVReturnSuccess ||
        !turned) {
      return NULL;
    }
    if (VTPixelRotationSessionRotateImage((VTPixelRotationSessionRef)_session, source, turned) !=
        noErr) {
      CVPixelBufferRelease(turned);
      return NULL;
    }
    return turned;
  }
  return NULL;
}

@end
