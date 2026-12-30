#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

/// СВОИ: поворачивает кадр видео средствами самого телефона, без процессора.
/// Кадр остаётся в том же формате NV12, в котором его отдали камера или
/// аппаратный декодер.
@interface SvoiPixelTurn : NSObject

/// Кадр, повёрнутый по часовой стрелке на 0, 90, 180 или 270 градусов.
/// Вернувшийся кадр освобождает вызывающий. NULL: так повернуть нельзя,
/// нужен прежний путь.
- (CVPixelBufferRef)newTurned:(CVPixelBufferRef)source
                      degrees:(NSInteger)degrees CF_RETURNS_RETAINED;

@end
