#import "PulseOverlayWindow.h"

@implementation PulseOverlayWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.interactionEnabled || !self.interactionView) {
        return nil;
    }
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self.interactionView || [hit isDescendantOfView:self.interactionView]) {
        return hit;
    }
    return nil;
}

@end
