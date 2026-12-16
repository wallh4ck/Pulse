#import "PulseOverlayViewController.h"
#import "PulseOverlayWindow.h"
#import "PulseSparklineView.h"
#import "PulseMetrics.h"
#import "PulseStore.h"

static UIFont *gPulseLabelFont;
static UIFont *gPulseValueFont;
static UIFont *gPulseCLIFont;
static UIColor *gPulseSecondaryColor;
static UIColor *gPulsePrimaryColor;
static UIColor *gPulseGreenColor;
static UIColor *gPulseOrangeColor;
static UIColor *gPulseRedColor;
static UIColor *gPulseCardColor;
static UIColor *gPulseBorderColor;
static UIColor *gPulseBrandColor;

static void PulseCacheAppearance(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gPulseLabelFont = [UIFont fontWithName:@"Menlo" size:9.0] ?:
                          [UIFont monospacedDigitSystemFontOfSize:9.0 weight:UIFontWeightMedium];
        gPulseValueFont = [UIFont fontWithName:@"Menlo" size:11.5] ?:
                          [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightRegular];
        gPulseCLIFont = [UIFont fontWithName:@"Menlo" size:11.5] ?:
                        [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightRegular];
        gPulseSecondaryColor = [UIColor colorWithWhite:0.62 alpha:1.0];
        gPulsePrimaryColor = [UIColor colorWithWhite:0.96 alpha:1.0];
        gPulseGreenColor = UIColor.systemGreenColor;
        gPulseOrangeColor = UIColor.systemOrangeColor;
        gPulseRedColor = UIColor.systemRedColor;
        gPulseCardColor = [UIColor colorWithRed:0.035 green:0.055 blue:0.085 alpha:0.94];
        gPulseBorderColor = [UIColor colorWithRed:0.30 green:0.70 blue:1.0 alpha:0.22];
        gPulseBrandColor = [UIColor colorWithRed:0.35 green:0.80 blue:1.0 alpha:1.0];
    });
}

static UIColor *PulseAccentColor(PulseMetric metric) {
    switch (metric) {
        case PulseMetricFrametime:
        case PulseMetric01PercentLow:
        case PulseMetricCPU:
            return gPulseOrangeColor;
        case PulseMetricCPUTemp:
            return gPulseRedColor;
        default:
            return gPulseGreenColor;
    }
}

@implementation PulseOverlayViewController {
    UIView *_card;
    UIView *_headerDot;
    UIView *_headerRule;
    UILabel *_headerTitle;
    UILabel *_headerDetail;
    UILabel *_cliLabel;
    NSArray<UILabel *> *_nameLabels;
    NSArray<UILabel *> *_valueLabels;
    NSArray<PulseSparklineView *> *_graphViews;
    UIPanGestureRecognizer *_pan;
    PulseMetrics *_metrics;
    NSDictionary<NSString *, id> *_preferences;
    BOOL _show[PulseMetricCount];
    BOOL _graphs[PulseMetricCount];
    BOOL _cliMode;
    BOOL _custom;
    CGFloat _scale;
    NSInteger _visibleCount;
    NSInteger _cliLineCount;
    CGPoint _panStartCenter;
    double _customX;
    double _customY;
    BOOL _hasCustomPosition;
    CGRect _lastBounds;
    UIEdgeInsets _lastSafeArea;
}

- (void)loadView {
    PulseCacheAppearance();
    UIView *root = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    root.backgroundColor = UIColor.clearColor;
    root.opaque = NO;
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.view = root;

    _card = [[UIView alloc] initWithFrame:CGRectZero];
    _card.opaque = NO;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    [root addSubview:_card];

    _headerDot = [[UIView alloc] initWithFrame:CGRectZero];
    _headerDot.backgroundColor = gPulseBrandColor;
    _headerDot.layer.cornerRadius = 3.0;
    [_card addSubview:_headerDot];

    _headerTitle = [[UILabel alloc] initWithFrame:CGRectZero];
    _headerTitle.text = @"PULSE";
    _headerTitle.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
    _headerTitle.textColor = gPulsePrimaryColor;
    [_card addSubview:_headerTitle];

    _headerDetail = [[UILabel alloc] initWithFrame:CGRectZero];
    _headerDetail.text = @"SYSTEM MONITOR";
    _headerDetail.font = [UIFont monospacedDigitSystemFontOfSize:8.0 weight:UIFontWeightMedium];
    _headerDetail.textColor = gPulseBrandColor;
    _headerDetail.textAlignment = NSTextAlignmentRight;
    [_card addSubview:_headerDetail];

    _headerRule = [[UIView alloc] initWithFrame:CGRectZero];
    _headerRule.backgroundColor = gPulseBorderColor;
    [_card addSubview:_headerRule];

    NSMutableArray<UILabel *> *names = [NSMutableArray arrayWithCapacity:PulseMetricCount];
    NSMutableArray<UILabel *> *values = [NSMutableArray arrayWithCapacity:PulseMetricCount];
    NSMutableArray<PulseSparklineView *> *graphs = [NSMutableArray arrayWithCapacity:PulseMetricCount];
    for (PulseMetric i = 0; i < PulseMetricCount; i++) {
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectZero];
        name.font = gPulseLabelFont;
        name.textColor = gPulseSecondaryColor;
        name.text = PulseMetricShortLabels[i];
        name.backgroundColor = UIColor.clearColor;
        name.opaque = NO;
        name.userInteractionEnabled = NO;
        [_card addSubview:name];
        [names addObject:name];

        UILabel *value = [[UILabel alloc] initWithFrame:CGRectZero];
        value.font = gPulseValueFont;
        value.textColor = gPulsePrimaryColor;
        value.textAlignment = NSTextAlignmentRight;
        value.backgroundColor = UIColor.clearColor;
        value.opaque = NO;
        value.userInteractionEnabled = NO;
        [_card addSubview:value];
        [values addObject:value];

        PulseSparklineView *graph = [[PulseSparklineView alloc] initWithFrame:CGRectZero];
        [graph setStrokeColor:PulseAccentColor(i)];
        [_card addSubview:graph];
        [graphs addObject:graph];
    }
    _nameLabels = names;
    _valueLabels = values;
    _graphViews = graphs;

    _cliLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _cliLabel.font = gPulseCLIFont;
    _cliLabel.textColor = gPulsePrimaryColor;
    _cliLabel.textAlignment = NSTextAlignmentCenter;
    _cliLabel.numberOfLines = 0;
    _cliLabel.backgroundColor = UIColor.clearColor;
    _cliLabel.opaque = NO;
    _cliLabel.userInteractionEnabled = NO;
    _cliLabel.shadowColor = UIColor.blackColor;
    _cliLabel.shadowOffset = CGSizeMake(0.0, 1.0);
    _cliLabel.layer.shadowRadius = 1.5;
    _cliLabel.layer.shadowOpacity = 0.95;
    [_card addSubview:_cliLabel];

    _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pulse_pan:)];
    [_card addGestureRecognizer:_pan];
    _lastBounds = CGRectNull;
    _lastSafeArea = UIEdgeInsetsZero;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _metrics = [[PulseMetrics alloc] init];
    __weak typeof(self) weakSelf = self;
    _metrics.updateHandler = ^(PulseMetricUpdate *update) {
        [weakSelf pulse_applyUpdate:update];
    };
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(pulse_batteryChanged)
        name:UIDeviceBatteryLevelDidChangeNotification object:nil];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)applyPreferences:(NSDictionary<NSString *, id> *)preferences {
    _preferences = [preferences copy];
    _cliMode = [preferences[@"cliMode"] boolValue];
    _scale = MAX(0.3, MIN(1.5, (CGFloat)[preferences[@"overlayScale"] floatValue]));
    NSString *position = preferences[@"overlayPosition"] ?: @"top_left";
    _custom = !_cliMode && [position isEqualToString:@"custom"];
    if (!_hasCustomPosition) {
        const double savedX = [preferences[@"customX"] doubleValue];
        const double savedY = [preferences[@"customY"] doubleValue];
        if (savedX >= 0.0 && savedY >= 0.0) {
            _customX = savedX;
            _customY = savedY;
            _hasCustomPosition = YES;
        }
    }
    _visibleCount = 0;

    for (PulseMetric i = 0; i < PulseMetricCount; i++) {
        static NSString *const metricKeys[PulseMetricCount] = {
            @"showFPS", @"showFrametime", @"show1PercentLow", @"show01PercentLow",
            @"showCPU", @"showRAM", @"showNetwork", @"showBattery", @"showCPUTemp"
        };
        static NSString *const graphKeys[PulseMetricCount] = {
            @"graphFPS", @"graphFrametime", @"graph1PercentLow", @"graph01PercentLow",
            @"graphCPU", @"graphRAM", @"graphNetwork", @"graphBattery", @"graphCPUTemp"
        };
        _show[i] = [preferences[metricKeys[i]] boolValue];
        _graphs[i] = _show[i] && !_cliMode && [preferences[graphKeys[i]] boolValue];
        if (_show[i]) {
            _visibleCount++;
        }
        _nameLabels[i].hidden = _cliMode || !_show[i];
        _valueLabels[i].hidden = _cliMode || !_show[i];
        _graphViews[i].hidden = !_graphs[i];
        if (!_graphs[i]) {
            [_graphViews[i] setGraphPath:NULL];
        }
    }

    _cliLineCount =
        (_show[PulseMetricFPS] || _show[PulseMetricFrametime] ||
         _show[PulseMetricCPU] || _show[PulseMetricRAM]) +
        (_show[PulseMetric1PercentLow] || _show[PulseMetric01PercentLow] ||
         _show[PulseMetricBattery] || _show[PulseMetricCPUTemp]) +
        _show[PulseMetricNetwork];

    _cliLabel.hidden = !_cliMode;
    _headerDot.hidden = _cliMode;
    _headerTitle.hidden = _cliMode;
    _headerDetail.hidden = _cliMode;
    _headerRule.hidden = _cliMode;
    if (_cliMode) {
        _card.backgroundColor = UIColor.clearColor;
        _card.layer.borderWidth = 0.0;
        _card.layer.borderColor = NULL;
        _card.layer.cornerRadius = 0.0;
        _card.layer.shadowOpacity = 0.0;
    } else {
        _card.backgroundColor = gPulseCardColor;
        _card.layer.borderWidth = 0.5;
        _card.layer.borderColor = gPulseBorderColor.CGColor;
        _card.layer.cornerRadius = 16.0;
        _card.layer.shadowColor = UIColor.blackColor.CGColor;
        _card.layer.shadowOpacity = 0.28;
        _card.layer.shadowRadius = 12.0;
        _card.layer.shadowOffset = CGSizeMake(0.0, 5.0);
    }
    _pan.enabled = _custom;
    _card.userInteractionEnabled = _custom;
    self.view.userInteractionEnabled = _custom;
    if ([self.view.window isKindOfClass:PulseOverlayWindow.class]) {
        PulseOverlayWindow *window = (PulseOverlayWindow *)self.view.window;
        window.interactionView = _card;
        window.interactionEnabled = _custom;
    }
    [_metrics configureWithPreferences:_preferences];
    [self pulse_updateBatteryMonitoring];
    [self pulse_batteryChanged];
    [self pulse_rebuildCardLayout];
    [self pulse_positionCard];
}

- (void)setActive:(BOOL)active {
    if (_active == active) {
        return;
    }
    _active = active;
    if (active) {
        [self pulse_updateBatteryMonitoring];
        [self pulse_batteryChanged];
        [_metrics start];
    } else {
        [_metrics stop];
        [self pulse_updateBatteryMonitoring];
    }
}

- (void)pulse_updateBatteryMonitoring {
    const BOOL showBattery = [_preferences[@"showBattery"] boolValue];
    UIDevice *device = UIDevice.currentDevice;
    const BOOL monitoring = self.isActive && showBattery;
    if (device.batteryMonitoringEnabled != monitoring) {
        device.batteryMonitoringEnabled = monitoring;
    }
}

- (void)pulse_batteryChanged {
    if ([_preferences[@"showBattery"] boolValue]) {
        [_metrics updateBatteryLevel:UIDevice.currentDevice.batteryLevel];
    }
}

- (void)pulse_rebuildCardLayout {
    const BOOL anyGraph = !_cliMode && ({
        BOOL found = NO;
        for (PulseMetric i = 0; i < PulseMetricCount; i++) {
            if (_graphs[i]) { found = YES; break; }
        }
        found;
    });
    CGFloat width;
    CGFloat height;
    if (_cliMode) {
        const CGFloat availableWidth = MAX(120.0, CGRectGetWidth(self.view.bounds) / _scale - 16.0);
        width = MIN(340.0, availableWidth);
        height = MAX(1, _cliLineCount) * 15.0 + 4.0;
        _cliLabel.frame = CGRectMake(4.0, 2.0, width - 8.0, height - 4.0);
    } else {
        width = MIN(anyGraph ? 288.0 : 250.0,
                    MAX(160.0, CGRectGetWidth(self.view.bounds) / _scale - 16.0));
        height = MAX(1, _visibleCount) * 20.0 + 48.0;
        _headerDot.frame = CGRectMake(12.0, 14.0, 6.0, 6.0);
        _headerTitle.frame = CGRectMake(25.0, 7.0, 70.0, 20.0);
        _headerDetail.frame = CGRectMake(width - 118.0, 9.0, 106.0, 16.0);
        _headerRule.frame = CGRectMake(12.0, 32.0, width - 24.0, 0.5);
        NSInteger row = 0;
        for (PulseMetric i = 0; i < PulseMetricCount; i++) {
            if (!_show[i]) {
                continue;
            }
            const CGFloat y = 40.0 + row * 20.0;
            _nameLabels[i].frame = CGRectMake(10.0, y, 54.0, 18.0);
            const CGFloat valueRight = _graphs[i] ? width - 72.0 : width - 10.0;
            _valueLabels[i].frame = CGRectMake(66.0, y, valueRight - 66.0, 18.0);
            _graphViews[i].frame = CGRectMake(width - 66.0, y + 2.0, 56.0, 14.0);
            row++;
        }
    }
    _card.bounds = CGRectMake(0.0, 0.0, width, height);
    const CGFloat contentsScale = UIScreen.mainScreen.scale * MAX(1.0, _scale);
    _card.layer.contentsScale = contentsScale;
    for (PulseMetric i = 0; i < PulseMetricCount; i++) {
        _nameLabels[i].contentScaleFactor = contentsScale;
        _nameLabels[i].layer.contentsScale = contentsScale;
        _valueLabels[i].contentScaleFactor = contentsScale;
        _valueLabels[i].layer.contentsScale = contentsScale;
        [_graphViews[i] setContentsScale:contentsScale];
    }
    for (UILabel *label in @[_headerTitle, _headerDetail]) {
        label.contentScaleFactor = contentsScale;
        label.layer.contentsScale = contentsScale;
    }
    _headerDot.layer.contentsScale = contentsScale;
    _headerRule.layer.contentsScale = contentsScale;
    _cliLabel.contentScaleFactor = contentsScale;
    _cliLabel.layer.contentsScale = contentsScale;
}

- (CGPoint)pulse_clampedCenter:(CGPoint)center useSafeArea:(BOOL)useSafeArea {
    const CGSize size = _card.bounds.size;
    const CGFloat scaledWidth = size.width * _scale;
    const CGFloat scaledHeight = size.height * _scale;
    const CGRect bounds = self.view.bounds;
    const UIEdgeInsets safe = useSafeArea ? self.view.safeAreaInsets : UIEdgeInsetsZero;
    const CGFloat minimumX = CGRectGetMinX(bounds) + safe.left + 4.0 + scaledWidth * 0.5;
    const CGFloat maximumX = CGRectGetMaxX(bounds) - safe.right - 4.0 - scaledWidth * 0.5;
    const CGFloat minimumY = CGRectGetMinY(bounds) + safe.top + 4.0 + scaledHeight * 0.5;
    const CGFloat maximumY = CGRectGetMaxY(bounds) - safe.bottom - 4.0 - scaledHeight * 0.5;
    center.x = minimumX > maximumX ? CGRectGetMidX(bounds) : MAX(minimumX, MIN(maximumX, center.x));
    center.y = minimumY > maximumY ? CGRectGetMidY(bounds) : MAX(minimumY, MIN(maximumY, center.y));
    return center;
}

- (void)pulse_positionCard {
    if (!_preferences || CGRectIsEmpty(self.view.bounds)) {
        return;
    }
    const CGRect bounds = self.view.bounds;
    const UIEdgeInsets safe = self.view.safeAreaInsets;
    const CGSize size = _card.bounds.size;
    const CGFloat width = size.width * _scale;
    const CGFloat height = size.height * _scale;
    CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));

    if (_cliMode) {
        center.x = CGRectGetMidX(bounds);
        center.y = CGRectGetMaxY(bounds) - safe.bottom - 4.0 - height * 0.5;
    } else if (_custom) {
        if (_hasCustomPosition) {
            center = CGPointMake(_customX, _customY);
        } else {
            center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
            _customX = center.x;
            _customY = center.y;
            _hasCustomPosition = YES;
        }
        center = [self pulse_clampedCenter:center useSafeArea:NO];
        _customX = center.x;
        _customY = center.y;
    } else {
        NSString *position = _preferences[@"overlayPosition"] ?: @"top_left";
        const BOOL top = [position hasPrefix:@"top"];
        if ([position hasSuffix:@"left"]) {
            center.x = CGRectGetMinX(bounds) + safe.left + 8.0 + width * 0.5;
        } else if ([position hasSuffix:@"right"]) {
            center.x = CGRectGetMaxX(bounds) - safe.right - 8.0 - width * 0.5;
        }
        if (top) {
            center.y = CGRectGetMinY(bounds) + safe.top + 8.0 + height * 0.5;
        } else {
            center.y = CGRectGetMaxY(bounds) - safe.bottom - 8.0 - height * 0.5;
        }
    }
    _card.transform = CGAffineTransformMakeScale(_scale, _scale);
    _card.center = center;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!_preferences) {
        return;
    }
    const CGRect bounds = self.view.bounds;
    const UIEdgeInsets safe = self.view.safeAreaInsets;
    if (CGRectIsNull(_lastBounds) || !CGRectEqualToRect(bounds, _lastBounds) ||
        !UIEdgeInsetsEqualToEdgeInsets(safe, _lastSafeArea)) {
        _lastBounds = bounds;
        _lastSafeArea = safe;
        [self pulse_rebuildCardLayout];
        [self pulse_positionCard];
    }
}

- (void)pulse_pan:(UIPanGestureRecognizer *)recognizer {
    if (!_custom) {
        return;
    }
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        _panStartCenter = _card.center;
    }
    if (recognizer.state == UIGestureRecognizerStateBegan ||
        recognizer.state == UIGestureRecognizerStateChanged) {
        const CGPoint translation = [recognizer translationInView:self.view];
        CGPoint center = CGPointMake(_panStartCenter.x + translation.x,
                                     _panStartCenter.y + translation.y);
        _card.center = [self pulse_clampedCenter:center useSafeArea:NO];
        _customX = _card.center.x;
        _customY = _card.center.y;
        _hasCustomPosition = YES;
    }
    if (recognizer.state == UIGestureRecognizerStateEnded ||
        recognizer.state == UIGestureRecognizerStateCancelled) {
        _customX = _card.center.x;
        _customY = _card.center.y;
        _hasCustomPosition = YES;
        [PulseStore.sharedStore saveCustomX:_customX y:_customY];
    }
}

- (void)pulse_applyUpdate:(PulseMetricUpdate *)update {
    for (PulseMetric i = 0; i < PulseMetricCount; i++) {
        if (!_show[i]) {
            continue;
        }
        NSString *value = update.values[@(i)];
        UILabel *label = _valueLabels[i];
        if (value && ![label.text isEqualToString:value]) {
            label.text = value;
        }
        if (_graphs[i]) {
            CGPathRef path = (__bridge CGPathRef)update.graphPaths[@(i)];
            [_graphViews[i] setGraphPath:path];
        }
    }
    if (_cliMode && _cliLineCount != (NSInteger)update.cliLineCount) {
        _cliLineCount = (NSInteger)update.cliLineCount;
        [self pulse_rebuildCardLayout];
        [self pulse_positionCard];
    }
    if (_cliMode && ![_cliLabel.text isEqualToString:update.cliText]) {
        _cliLabel.text = update.cliText;
    }
}

@end
