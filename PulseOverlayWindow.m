#import "PulseOverlayWindow.h"

@implementation PulseOverlayWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *panel = self.panelView;
    if (!self.panelInteractionEnabled || !panel || panel.hidden || panel.alpha <= 0.01) {
        return nil;
    }
    if (!self.rootViewController || self.rootViewController.view.hidden) {
        return nil;
    }
    CGRect panelRect = [panel convertRect:panel.bounds toView:self];
    if (CGRectIsEmpty(panelRect) || !CGRectContainsPoint(panelRect, point)) {
        return nil;
    }
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit || hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    if (![hit isDescendantOfView:panel]) {
        return nil;
    }
    return hit;
}

@end
