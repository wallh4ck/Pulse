#import "PulseOverlayViewController.h"
#import "PulseOverlayWindow.h"
#import "PulseStore.h"
#import "PulseMetrics.h"
#import "PulseSparklineView.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

#define kPulseHistoryCapacity 120
#define kPulseRowHeight 21.0
#define kPulsePanelPadding 8.0
#define kPulseRowSpacing 1.0
#define kPulseGraphWidth 64.0
#define kPulseGraphHeight 14.0
#define kPulseGraphSpacing 1.0
#define kPulsePanelCornerRadius 14.0
#define kPulsePanelMargin 10.0

static NSString * const kPulseMetricTitles[PulseMetricCount] = {
    @"FPS",
    @"CPU Temp",
    @"RAM",
    @"CPU",
    @"Frame Time",
    @"FPS 1% Low",
    @"FPS 0.1% Low",
    @"Battery"
};

static NSString * const kPulseShowKeys[PulseMetricCount] = {
    @"showFPS",
    @"showTemp",
    @"showRAM",
    @"showCPU",
    @"showFrameTime",
    @"showFPS1Low",
    @"showFPS01Low",
    @"showBattery"
};

static NSString * const kPulseGraphKeys[PulseMetricCount] = {
    @"graphFPS",
    @"graphTemp",
    @"graphRAM",
    @"graphCPU",
    @"graphFrameTime",
    @"graphFPS1Low",
    @"graphFPS01Low",
    @"graphBattery"
};

typedef struct {
    double values[kPulseHistoryCapacity];
    NSUInteger count;
    NSUInteger writeIndex;
} PulseHistory;

static void PulseHistoryReset(PulseHistory *history) {
    if (!history) return;
    memset(history->values, 0, sizeof(history->values));
    history->count = 0;
    history->writeIndex = 0;
}

static void PulseHistoryPush(PulseHistory *history, double value) {
    if (!history) return;
    history->values[history->writeIndex] = value;
    history->writeIndex = (history->writeIndex + 1) % kPulseHistoryCapacity;
    if (history->count < kPulseHistoryCapacity) {
        history->count++;
    }
}

static NSUInteger PulseHistoryCopyOrdered(PulseHistory *history, double *outValues) {
    if (!history || !outValues || history->count == 0) {
        return 0;
    }
    NSUInteger count = history->count;
    if (count < kPulseHistoryCapacity) {
        for (NSUInteger i = 0; i < count; i++) {
            outValues[i] = history->values[i];
        }
    } else {
        NSUInteger oldest = history->writeIndex % kPulseHistoryCapacity;
        for (NSUInteger i = 0; i < count; i++) {
            outValues[i] = history->values[(oldest + i) % kPulseHistoryCapacity];
        }
    }
    return count;
}

static NSString *PulseFormatMetricValue(NSUInteger metric, double value, BOOL valid) {
    if (!valid || !isfinite(value)) {
        return @"N/A";
    }
    switch (metric) {
        case PulseMetricFPS:
            return [NSString stringWithFormat:@"%.0f", value];
        case PulseMetricTemp:
            return [NSString stringWithFormat:@"%.1f°C", value];
        case PulseMetricRAM:
        case PulseMetricCPU:
        case PulseMetricBattery:
            return [NSString stringWithFormat:@"%.0f%%", value];
        case PulseMetricFrameTime:
            return [NSString stringWithFormat:@"%.1f ms", value];
        case PulseMetricFPS1Low:
        case PulseMetricFPS01Low:
            return [NSString stringWithFormat:@"%.0f", value];
        default:
            return @"N/A";
    }
}

@interface PulseOverlayViewController () <PulseMetricsDelegate, PulseSettingsObserver> {
    PulseStore *_store;
    PulseMetrics *_metrics;

    UIView *_panelView;
    UIVisualEffectView *_blurView;
    UIView *_tintView;
    UIStackView *_rowsStack;
    NSMutableArray<UIStackView *> *_rowViews;
    NSMutableArray<UILabel *> *_labels;
    NSMutableArray<NSLayoutConstraint *> *_labelWidthConstraints;
    NSMutableArray<PulseSparklineView *> *_sparklines;
    NSMutableArray<NSString *> *_lastLabelStrings;

    PulseHistory _histories[PulseMetricCount];
    double _latestValues[PulseMetricCount];
    BOOL _latestValid[PulseMetricCount];

    BOOL _overlayActive;
    BOOL _isDragging;
    CGPoint _panStartCenter;
    UIPanGestureRecognizer *_panGesture;

    NSString *_themeName;
    NSString *_positionName;
    BOOL _themeIsDark;
    CGFloat _scale;
    CGFloat _labelColumnWidth;
    CGFloat _customX;
    CGFloat _customY;
    BOOL _showMetric[PulseMetricCount];
    BOOL _graphMetric[PulseMetricCount];
    BOOL _hasAnyVisibleGraph;

    UIColor *_accentColor;
    UIColor *_primaryTextColor;
    UIColor *_secondaryTextColor;
}
@property (nonatomic, strong, readwrite) UIView *panelView;
@end

@implementation PulseOverlayViewController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _store = [PulseStore sharedStore];
        _metrics = [[PulseMetrics alloc] init];
        _metrics.delegate = self;
        _scale = 1.0;
        _customX = 0.5;
        _customY = 0.5;
        _themeName = nil;
        _positionName = @"topLeft";
        _overlayActive = NO;
        _isDragging = NO;
        _rowViews = [NSMutableArray array];
        _labels = [NSMutableArray array];
        _labelWidthConstraints = [NSMutableArray array];
        _sparklines = [NSMutableArray array];
        _lastLabelStrings = [NSMutableArray array];
        for (NSUInteger i = 0; i < PulseMetricCount; i++) {
            PulseHistoryReset(&_histories[i]);
            _latestValues[i] = 0.0;
            _latestValid[i] = NO;
            _showMetric[i] = YES;
            _graphMetric[i] = YES;
            [_lastLabelStrings addObject:@""];
        }
        [PulseStore addSettingsObserver:self];
    }
    return self;
}

- (void)dealloc {
    [PulseStore removeSettingsObserver:self];
    [_metrics stop];
    _metrics.delegate = nil;
}

- (void)loadView {
    UIView *root = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    root.backgroundColor = [UIColor clearColor];
    root.opaque = NO;
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.view = root;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self buildOverlayViews];
    [self applySettings];
}

- (void)buildOverlayViews {
    UIView *panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.backgroundColor = [UIColor clearColor];
    panel.opaque = NO;
    panel.translatesAutoresizingMaskIntoConstraints = YES;
    panel.layer.cornerRadius = kPulsePanelCornerRadius;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    panel.layer.masksToBounds = YES;
    panel.layer.borderWidth = 0.8;
    panel.userInteractionEnabled = NO;
    panel.hidden = YES;
    self.panelView = panel;
    _panelView = panel;
    [self.view addSubview:panel];

    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:nil];
    blur.translatesAutoresizingMaskIntoConstraints = NO;
    blur.userInteractionEnabled = NO;
    [panel addSubview:blur];
    _blurView = blur;

    UIView *tint = [[UIView alloc] initWithFrame:CGRectZero];
    tint.translatesAutoresizingMaskIntoConstraints = NO;
    tint.userInteractionEnabled = NO;
    tint.backgroundColor = [UIColor clearColor];
    [panel addSubview:tint];
    _tintView = tint;

    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.distribution = UIStackViewDistributionFill;
    stack.spacing = kPulseRowSpacing;
    stack.userInteractionEnabled = NO;
    [panel addSubview:stack];
    _rowsStack = stack;

    [NSLayoutConstraint activateConstraints:@[
        [blur.topAnchor constraintEqualToAnchor:panel.topAnchor],
        [blur.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [blur.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        [blur.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor],
        [tint.topAnchor constraintEqualToAnchor:panel.topAnchor],
        [tint.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [tint.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        [tint.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:panel.topAnchor constant:kPulsePanelPadding],
        [stack.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:kPulsePanelPadding],
        [stack.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-kPulsePanelPadding],
        [stack.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-kPulsePanelPadding]
    ]];

    UIFont *font = [UIFont monospacedDigitSystemFontOfSize:13.5 weight:UIFontWeightMedium];

    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        UIStackView *row = [[UIStackView alloc] initWithFrame:CGRectZero];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.axis = UILayoutConstraintAxisHorizontal;
        row.alignment = UIStackViewAlignmentCenter;
        row.distribution = UIStackViewDistributionFill;
        row.spacing = kPulseGraphSpacing;
        row.userInteractionEnabled = NO;
        [row.heightAnchor constraintEqualToConstant:kPulseRowHeight].active = YES;

        UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.numberOfLines = 1;
        label.lineBreakMode = NSLineBreakByClipping;
        label.textAlignment = NSTextAlignmentLeft;
        label.userInteractionEnabled = NO;
        label.font = font;
        NSLayoutConstraint *labelWidth = [label.widthAnchor constraintEqualToConstant:0.0];
        labelWidth.priority = UILayoutPriorityRequired;
        labelWidth.active = YES;
        [_labelWidthConstraints addObject:labelWidth];
        [label setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [label setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        PulseSparklineView *sparkline = [[PulseSparklineView alloc] initWithFrame:CGRectZero];
        sparkline.translatesAutoresizingMaskIntoConstraints = NO;
        [sparkline.widthAnchor constraintEqualToConstant:kPulseGraphWidth].active = YES;
        [sparkline.heightAnchor constraintEqualToConstant:kPulseGraphHeight].active = YES;
        [sparkline setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [sparkline setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        [row addArrangedSubview:label];
        [row addArrangedSubview:sparkline];
        [stack addArrangedSubview:row];

        [_rowViews addObject:row];
        [_labels addObject:label];
        [_sparklines addObject:sparkline];
    }

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    pan.enabled = NO;
    [panel addGestureRecognizer:pan];
    _panGesture = pan;

    [self updateThemeColors];
    [self refreshAllMetricLabels];
}

- (UIEdgeInsets)effectiveSafeAreaInsets {
    if (self.view.window) {
        return self.view.safeAreaInsets;
    }
    return UIEdgeInsetsZero;
}

- (void)updateThemeColors {
    BOOL dark = NO;
    if ([_themeName isEqualToString:@"dark"]) {
        dark = YES;
    } else if ([_themeName isEqualToString:@"light"]) {
        dark = NO;
    } else {
        UIUserInterfaceStyle style = self.traitCollection.userInterfaceStyle;
        dark = (style == UIUserInterfaceStyleDark);
    }
    _themeIsDark = dark;

    UIBlurEffectStyle blurStyle = dark ? UIBlurEffectStyleSystemUltraThinMaterialDark : UIBlurEffectStyleSystemUltraThinMaterialLight;
    _blurView.effect = [UIBlurEffect effectWithStyle:blurStyle];
    _tintView.backgroundColor = dark ? [UIColor colorWithWhite:0.03 alpha:0.26] : [UIColor colorWithWhite:1.0 alpha:0.30];
    _panelView.layer.borderColor = (dark ? [UIColor colorWithWhite:1.0 alpha:0.30] : [UIColor colorWithWhite:0.0 alpha:0.12]).CGColor;
    _accentColor = dark ? [UIColor colorWithRed:0.24 green:0.84 blue:1.0 alpha:1.0]
                        : [UIColor colorWithRed:0.0 green:0.44 blue:0.74 alpha:1.0];
    _primaryTextColor = dark ? [UIColor colorWithWhite:0.99 alpha:1.0] : [UIColor colorWithWhite:0.05 alpha:1.0];
    _secondaryTextColor = dark ? [UIColor colorWithWhite:0.86 alpha:0.78] : [UIColor colorWithWhite:0.10 alpha:0.68];
    for (PulseSparklineView *sparkline in _sparklines) {
        sparkline.lineColor = _accentColor;
    }
}

- (void)refreshAllMetricLabels {
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        [_lastLabelStrings replaceObjectAtIndex:i withObject:@""];
        [self updateLabelForMetric:i];
    }
}

- (void)updateLabelForMetric:(NSUInteger)index {
    if (index >= PulseMetricCount || index >= _labels.count) {
        return;
    }
    NSAttributedString *attributed = nil;
    if (_showMetric[index]) {
        NSString *valueString = PulseFormatMetricValue(index, _latestValues[index], _latestValid[index]);
        NSString *title = kPulseMetricTitles[index];
        NSString *fullString = [NSString stringWithFormat:@"%@: %@", title, valueString];
        UILabel *label = [_labels objectAtIndex:index];
        if ([_lastLabelStrings[index] isEqualToString:fullString] && [label attributedText] != nil) {
            return;
        }
        [_lastLabelStrings replaceObjectAtIndex:index withObject:fullString];
        UIFont *font = [UIFont monospacedDigitSystemFontOfSize:13.5 weight:UIFontWeightMedium];
        NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:fullString attributes:@{
            NSFontAttributeName: font,
            NSForegroundColorAttributeName: _secondaryTextColor
        }];
        NSRange valueRange = NSMakeRange(title.length + 2, valueString.length);
        if (valueRange.location + valueRange.length <= text.length) {
            [text addAttribute:NSForegroundColorAttributeName value:_primaryTextColor range:valueRange];
        }
        attributed = text;
    }
    [[_labels objectAtIndex:index] setAttributedText:attributed];
}

- (void)applyEnabledState {
    if (!_panelView) {
        (void)self.view;
    }
    if (!_panelView) {
        return;
    }
    BOOL enabled = [_store boolForKey:@"enabled"];
    [self setOverlayActive:enabled];
}

- (void)refreshEnabledState {
    if (!_panelView) {
        return;
    }
    [self applySettings];
    [self applyEnabledState];
}

- (void)pulseSettingsChanged {
    [[PulseStore sharedStore] reload];
    if (!_panelView) {
        return;
    }
    [self applySettings];
    [self applyEnabledState];
}

- (CGFloat)measuredLabelColumnWidth {
    UIFont *font = [UIFont monospacedDigitSystemFontOfSize:13.5 weight:UIFontWeightMedium];
    CGFloat maxWidth = 0.0;
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        if (!_showMetric[i]) {
            continue;
        }
        NSString *valueString = PulseFormatMetricValue(i, _latestValues[i], _latestValid[i]);
        NSString *title = kPulseMetricTitles[i];
        NSString *fullString = [NSString stringWithFormat:@"%@: %@", title, valueString];
        CGFloat width = [fullString sizeWithAttributes:@{NSFontAttributeName: font}].width;
        if (width > maxWidth) {
            maxWidth = width;
        }
    }
    if (maxWidth <= 0.0) {
        return 0.0;
    }
    return ceil(maxWidth) + 2.0;
}

- (void)syncLabelColumnWidth {
    CGFloat newWidth = [self measuredLabelColumnWidth];
    if (fabs(newWidth - _labelColumnWidth) < 0.5) {
        return;
    }
    _labelColumnWidth = newWidth;
    for (NSLayoutConstraint *constraint in _labelWidthConstraints) {
        constraint.constant = _labelColumnWidth;
    }
    CGFloat baseWidth = kPulsePanelPadding * 2.0 + _labelColumnWidth;
    if (_hasAnyVisibleGraph) {
        baseWidth += kPulseGraphSpacing + kPulseGraphWidth;
    }
    if (baseWidth < kPulsePanelPadding * 2.0) {
        baseWidth = kPulsePanelPadding * 2.0;
    }
    _panelView.bounds = CGRectMake(0.0, 0.0, baseWidth, _panelView.bounds.size.height);
    _panelView.transform = CGAffineTransformMakeScale(_scale, _scale);
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    [self updatePanelPosition];
}

- (void)applySettings {
    if (!_panelView) {
        (void)self.view;
    }
    if (!_panelView) {
        return;
    }

    NSString *theme = [_store stringForKey:@"theme"] ?: @"auto";
    NSString *position = [_store stringForKey:@"position"] ?: @"topLeft";
    CGFloat scale = [_store floatForKey:@"scale"];
    if (scale < 0.5) scale = 0.5;
    if (scale > 1.2) scale = 1.2;
    CGFloat customX = [_store floatForKey:@"customX"];
    CGFloat customY = [_store floatForKey:@"customY"];
    if (!isfinite(customX)) customX = 0.5;
    if (!isfinite(customY)) customY = 0.5;
    customX = fminf(fmaxf(customX, 0.0), 1.0);
    customY = fminf(fmaxf(customY, 0.0), 1.0);

    BOOL themeChanged = !_themeName || ![_themeName isEqualToString:theme] || (_blurView.effect == nil);
    _themeName = theme;
    _positionName = position;
    _scale = scale;
    _customX = customX;
    _customY = customY;

    NSUInteger visibleCount = 0;
    BOOL anyGraph = NO;
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        BOOL show = [_store boolForKey:kPulseShowKeys[i]];
        BOOL graph = [_store boolForKey:kPulseGraphKeys[i]];
        _showMetric[i] = show;
        _graphMetric[i] = graph;
        BOOL showGraph = show && graph;
        _rowViews[i].hidden = !show;
        _sparklines[i].hidden = !showGraph;
        if (show) {
            visibleCount++;
            if (showGraph) {
                anyGraph = YES;
            }
        }
    }
    _hasAnyVisibleGraph = anyGraph;

    if (themeChanged) {
        [self updateThemeColors];
    }

    _labelColumnWidth = [self measuredLabelColumnWidth];
    for (NSLayoutConstraint *constraint in _labelWidthConstraints) {
        constraint.constant = _labelColumnWidth;
    }
    CGFloat baseWidth = kPulsePanelPadding * 2.0 + _labelColumnWidth;
    if (anyGraph) {
        baseWidth += kPulseGraphSpacing + kPulseGraphWidth;
    }
    if (baseWidth < kPulsePanelPadding * 2.0) {
        baseWidth = kPulsePanelPadding * 2.0;
    }
    CGFloat contentHeight = visibleCount > 0 ? ((CGFloat)visibleCount * kPulseRowHeight + (CGFloat)(visibleCount - 1) * kPulseRowSpacing) : 0.0;
    CGFloat baseHeight = contentHeight + kPulsePanelPadding * 2.0;
    _panelView.bounds = CGRectMake(0.0, 0.0, baseWidth, baseHeight);
    _panelView.transform = CGAffineTransformMakeScale(_scale, _scale);

    [_lastLabelStrings removeAllObjects];
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        [_lastLabelStrings addObject:@""];
    }
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        [self updateLabelForMetric:i];
    }

    double ordered[kPulseHistoryCapacity];
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        if (_showMetric[i] && _graphMetric[i]) {
            NSUInteger count = PulseHistoryCopyOrdered(&_histories[i], ordered);
            [_sparklines[i] updateWithValues:ordered count:count];
        }
    }

    BOOL isCustom = [position isEqualToString:@"custom"];
    _panGesture.enabled = isCustom;
    _panelView.userInteractionEnabled = isCustom;
    if (!isCustom) {
        _isDragging = NO;
    }
    _panelView.hidden = !_overlayActive;

    [self syncWindowInteraction];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    [self updatePanelPosition];
}

- (void)setOverlayActive:(BOOL)active {
    _overlayActive = active;
    if (!_panelView) {
        (void)self.view;
    }
    _panelView.hidden = !active;
    if (active) {
        [self applySettings];
        if (!_metrics.running) {
            [_metrics start];
        }
    } else {
        [_metrics stop];
        _isDragging = NO;
        [self syncWindowInteraction];
    }
}

- (void)syncWindowInteraction {
    if (![self.view.window isKindOfClass:[PulseOverlayWindow class]]) {
        return;
    }
    PulseOverlayWindow *window = (PulseOverlayWindow *)self.view.window;
    window.panelView = _panelView;
    window.panelInteractionEnabled = _overlayActive && [_positionName isEqualToString:@"custom"];
}

- (void)updatePanelPosition {
    if (!_panelView || !_panelView.superview) {
        return;
    }
    CGRect bounds = self.view.bounds;
    if (CGRectIsEmpty(bounds)) {
        return;
    }
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat visualWidth = _panelView.bounds.size.width * _scale;
    CGFloat visualHeight = _panelView.bounds.size.height * _scale;
    CGFloat margin = kPulsePanelMargin;

    CGFloat left = safe.left + margin;
    CGFloat right = bounds.size.width - safe.right - margin;
    CGFloat top = safe.top + margin;
    CGFloat bottom = bounds.size.height - safe.bottom - margin;
    if (right < left) {
        CGFloat mid = bounds.size.width * 0.5;
        left = mid;
        right = mid;
    }
    if (bottom < top) {
        CGFloat mid = bounds.size.height * 0.5;
        top = mid;
        bottom = mid;
    }

    CGFloat centerX = 0.0;
    CGFloat centerY = 0.0;

    if ([_positionName isEqualToString:@"topLeft"]) {
        centerX = left + visualWidth * 0.5;
        centerY = top + visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"topRight"]) {
        centerX = right - visualWidth * 0.5;
        centerY = top + visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"bottomLeft"]) {
        centerX = left + visualWidth * 0.5;
        centerY = bottom - visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"bottomRight"]) {
        centerX = right - visualWidth * 0.5;
        centerY = bottom - visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"topCenter"]) {
        centerX = (left + right) * 0.5;
        centerY = top + visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"bottomCenter"]) {
        centerX = (left + right) * 0.5;
        centerY = bottom - visualHeight * 0.5;
    } else {
        CGFloat spanX = (right - left) - visualWidth;
        CGFloat spanY = (bottom - top) - visualHeight;
        if (spanX > 0.0) {
            centerX = left + _customX * spanX + visualWidth * 0.5;
        } else {
            centerX = (left + right) * 0.5;
        }
        if (spanY > 0.0) {
            centerY = top + _customY * spanY + visualHeight * 0.5;
        } else {
            centerY = (top + bottom) * 0.5;
        }
    }

    CGFloat minCenterX = left + visualWidth * 0.5;
    CGFloat maxCenterX = right - visualWidth * 0.5;
    if (maxCenterX >= minCenterX) {
        centerX = fminf(fmaxf(centerX, minCenterX), maxCenterX);
    } else {
        centerX = (left + right) * 0.5;
    }
    CGFloat minCenterY = top + visualHeight * 0.5;
    CGFloat maxCenterY = bottom - visualHeight * 0.5;
    if (maxCenterY >= minCenterY) {
        centerY = fminf(fmaxf(centerY, minCenterY), maxCenterY);
    } else {
        centerY = (top + bottom) * 0.5;
    }

    _panelView.center = CGPointMake(centerX, centerY);
}

- (void)updateCustomCoordinatesForCenter:(CGPoint)center {
    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat visualWidth = _panelView.bounds.size.width * _scale;
    CGFloat visualHeight = _panelView.bounds.size.height * _scale;
    CGFloat margin = kPulsePanelMargin;
    CGFloat left = safe.left + margin;
    CGFloat right = bounds.size.width - safe.right - margin;
    CGFloat top = safe.top + margin;
    CGFloat bottom = bounds.size.height - safe.bottom - margin;
    CGFloat spanX = (right - left) - visualWidth;
    CGFloat spanY = (bottom - top) - visualHeight;
    if (spanX > 0.0) {
        CGFloat normalized = ((center.x - visualWidth * 0.5) - left) / spanX;
        _customX = fminf(fmaxf(normalized, 0.0), 1.0);
    } else {
        _customX = 0.5;
    }
    if (spanY > 0.0) {
        CGFloat normalized = ((center.y - visualHeight * 0.5) - top) / spanY;
        _customY = fminf(fmaxf(normalized, 0.0), 1.0);
    } else {
        _customY = 0.5;
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    if (![_positionName isEqualToString:@"custom"]) {
        return;
    }
    if (gesture.state == UIGestureRecognizerStateBegan) {
        _isDragging = YES;
        _panStartCenter = _panelView.center;
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint translation = [gesture translationInView:self.view];
        CGPoint candidate = CGPointMake(_panStartCenter.x + translation.x, _panStartCenter.y + translation.y);
        [self updateCustomCoordinatesForCenter:candidate];
        [self updatePanelPosition];
    } else if (gesture.state == UIGestureRecognizerStateEnded) {
        _isDragging = NO;
        [_store setFloat:(float)_customX forKey:@"customX"];
        [_store setFloat:(float)_customY forKey:@"customY"];
    } else if (gesture.state == UIGestureRecognizerStateCancelled || gesture.state == UIGestureRecognizerStateFailed) {
        _isDragging = NO;
        [self updatePanelPosition];
    }
}

- (void)refreshLayout {
    if (!_panelView) {
        return;
    }
    UIWindow *window = self.view.window;
    if (window && !CGRectIsEmpty(window.bounds) &&
        !CGRectEqualToRect(self.view.bounds, window.bounds)) {
        self.view.frame = window.bounds;
    }
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    if (!_isDragging) {
        [self updatePanelPosition];
    }
    [self syncWindowInteraction];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak typeof(self) weakSelf = self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        [weakSelf refreshLayout];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        [weakSelf refreshLayout];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf refreshLayout];
        });
    }];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIWindow *window = self.view.window;
    if (window && !CGRectIsEmpty(window.bounds) &&
        !CGRectEqualToRect(self.view.bounds, window.bounds)) {
        self.view.frame = window.bounds;
    }
    if (!_isDragging) {
        [self updatePanelPosition];
    }
    [self syncWindowInteraction];
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    if (!_isDragging) {
        [self updatePanelPosition];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self applyEnabledState];
    [self syncWindowInteraction];
    [self updatePanelPosition];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([_themeName isEqualToString:@"auto"] || _themeName == nil) {
        UIUserInterfaceStyle oldStyle = previousTraitCollection.userInterfaceStyle;
        UIUserInterfaceStyle newStyle = self.traitCollection.userInterfaceStyle;
        if (oldStyle != newStyle || _blurView.effect == nil) {
            [self updateThemeColors];
            [self refreshAllMetricLabels];
        }
    }
    [self updatePanelPosition];
}

- (void)pulseMetrics:(PulseMetrics *)metrics didUpdateValues:(const double *)values valid:(const BOOL *)valid {
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        _latestValues[i] = values[i];
        _latestValid[i] = valid[i];
        double historyValue = valid[i] ? values[i] : NAN;
        PulseHistoryPush(&_histories[i], historyValue);
    }

    double ordered[kPulseHistoryCapacity];
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        if (!_showMetric[i]) {
            continue;
        }
        [self updateLabelForMetric:i];
        if (_graphMetric[i]) {
            NSUInteger count = PulseHistoryCopyOrdered(&_histories[i], ordered);
            [_sparklines[i] updateWithValues:ordered count:count];
        }
    }
    [self syncLabelColumnWidth];
}

@end
