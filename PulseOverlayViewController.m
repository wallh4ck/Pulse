#import "PulseOverlayViewController.h"
#import "PulseOverlayWindow.h"
#import "PulseStore.h"
#import "PulseMetrics.h"
#import "PulseSparklineView.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

#define kPulseHistoryCapacity 120
#define kPulseRowHeight 20.0
#define kPulsePanelPadding 7.0
#define kPulseGraphWidth 60.0
#define kPulseGraphHeight 13.0
#define kPulsePanelCornerRadius 14.0
#define kPulsePanelMargin 10.0
#define kPulseLabelGap 5.0

static NSString * const kPulseMetricTitles[PulseMetricCount] = {
    @"FPS",
    @"Temp",
    @"RAM",
    @"CPU",
    @"Frame",
    @"1% Low",
    @"0.1% Low",
    @"Battery",
    @"DL",
    @"UL",
    @"Ping"
};

static NSString * const kPulseNetGraphTitles[PulseMetricCount] = {
    @"FPS", @"TEMP", @"RAM", @"CPU", @"FRM", @"1%L", @".1%L", @"BAT", @"DL", @"UL", @"PING"
};

// Net Graph prints segments in this order: frame rate, frame time, percentiles, load, network.
static const NSUInteger kPulseNetGraphOrder[PulseMetricCount] = {
    PulseMetricFPS, PulseMetricFrameTime, PulseMetricFPS1Low, PulseMetricFPS01Low,
    PulseMetricCPU, PulseMetricRAM, PulseMetricTemp, PulseMetricBattery,
    PulseMetricNetDown, PulseMetricNetUp, PulseMetricPing
};

static NSString * const kPulseShowKeys[PulseMetricCount] = {
    @"showFPS", @"showTemp", @"showRAM", @"showCPU", @"showFrameTime",
    @"showFPS1Low", @"showFPS01Low", @"showBattery",
    @"showNetDown", @"showNetUp", @"showPing"
};

static NSString * const kPulseGraphKeys[PulseMetricCount] = {
    @"graphFPS", @"graphTemp", @"graphRAM", @"graphCPU", @"graphFrameTime",
    @"graphFPS1Low", @"graphFPS01Low", @"graphBattery",
    @"graphNetDown", @"graphNetUp", @"graphPing"
};

typedef struct {
    double values[PulseMetricCount];
    BOOL valid[PulseMetricCount];
    PulseNetworkStatus status;
} PulseSnapshot;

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
    history->values[history->writeIndex] = value;
    history->writeIndex = (history->writeIndex + 1) % kPulseHistoryCapacity;
    if (history->count < kPulseHistoryCapacity) history->count++;
}

static NSUInteger PulseHistoryCopyOrdered(PulseHistory *history, double *outValues) {
    NSUInteger count = history->count;
    if (count < kPulseHistoryCapacity) {
        memcpy(outValues, history->values, sizeof(double) * count);
    } else {
        NSUInteger oldest = history->writeIndex % kPulseHistoryCapacity;
        for (NSUInteger i = 0; i < count; i++) {
            outValues[i] = history->values[(oldest + i) % kPulseHistoryCapacity];
        }
    }
    return count;
}

#pragma mark - Formatting (runs on the metrics work queue)

static NSString *PulseFormatSpeed(double bytesPerSecond) {
    double v = bytesPerSecond;
    if (v >= 1024.0 * 1024.0) {
        return [NSString stringWithFormat:@"%.1fMB/s", v / (1024.0 * 1024.0)];
    }
    if (v >= 1024.0) {
        return [NSString stringWithFormat:@"%.0fKB/s", v / 1024.0];
    }
    return [NSString stringWithFormat:@"%.0fB/s", v];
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
        case PulseMetricNetDown:
        case PulseMetricNetUp:
            return PulseFormatSpeed(value);
        case PulseMetricPing:
            return [NSString stringWithFormat:@"%.0fms", value];
        default:
            return @"N/A";
    }
}

#pragma mark - Cached resources

static UIFont *PulsePanelFont(void) {
    static UIFont *font = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightMedium];
    });
    return font;
}

static UIFont *PulseNetGraphFont(CGFloat size) {
    static UIFont *menlo11 = nil, *menlo12 = nil, *menlo10 = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        menlo10 = [UIFont fontWithName:@"Menlo" size:10.0] ?: [UIFont monospacedSystemFontOfSize:10.0 weight:UIFontWeightSemibold];
        menlo11 = [UIFont fontWithName:@"Menlo" size:11.0] ?: [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightSemibold];
        menlo12 = [UIFont fontWithName:@"Menlo" size:12.0] ?: [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightSemibold];
    });
    if (size >= 11.5) return menlo12;
    if (size >= 10.5) return menlo11;
    return menlo10;
}

@interface PulseOverlayViewController () <PulseMetricsDelegate, PulseSettingsObserver> {
    PulseStore *_store;
    PulseMetrics *_metrics;

    UIView *_panelView;
    NSMutableArray<UIView *> *_rows;
    NSMutableArray<UILabel *> *_titleLabels;
    NSMutableArray<UILabel *> *_valueLabels;
    NSMutableArray<PulseSparklineView *> *_sparklines;
    NSMutableArray<NSString *> *_lastValues;

    UILabel *_netGraphLabel;
    UIView *_netGraphContainer;
    NSArray<NSString *> *_netGraphParts;

    PulseHistory _histories[PulseMetricCount];
    double _latestValues[PulseMetricCount];
    BOOL _latestValid[PulseMetricCount];
    BOOL _lastPushedValid[PulseMetricCount];

    BOOL _overlayActive;
    BOOL _isDragging;
    CGPoint _panStartCenter;
    UIPanGestureRecognizer *_panGesture;

    NSString *_themeName;
    NSString *_positionName;
    BOOL _themeIsDark;
    BOOL _isNetGraphMode;
    CGFloat _scale;
    CGFloat _labelColumnWidth;
    CGFloat _customX;
    CGFloat _customY;
    BOOL _showMetric[PulseMetricCount];
    BOOL _graphMetric[PulseMetricCount];
    BOOL _hasAnyVisibleGraph;
    NSUInteger _visibleCount;
    PulseNetworkStatus _lastNetworkStatus;

    UIColor *_accentColor;
    UIColor *_primaryTextColor;
    UIColor *_secondaryTextColor;
}
@end

@implementation PulseOverlayViewController

@synthesize panelView = _panelView;

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _store = [PulseStore sharedStore];
        _metrics = [[PulseMetrics alloc] init];
        _metrics.delegate = self;
        _scale = 1.0;
        _customX = 0.5;
        _customY = 0.5;
        _positionName = @"topLeft";
        _rows = [NSMutableArray array];
        _titleLabels = [NSMutableArray array];
        _valueLabels = [NSMutableArray array];
        _sparklines = [NSMutableArray array];
        _lastValues = [NSMutableArray array];
        for (NSUInteger i = 0; i < PulseMetricCount; i++) {
            PulseHistoryReset(&_histories[i]);
            _showMetric[i] = YES;
            _graphMetric[i] = NO;
            [_lastValues addObject:@""];
        }
        [PulseStore addSettingsObserver:self];
    }
    return self;
}

- (void)dealloc {
    [PulseStore removeSettingsObserver:self];
    _metrics.delegate = nil;
    [_metrics stop];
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

#pragma mark - Build

- (void)buildOverlayViews {
    // --- panel (graphic themes). Manual frames only: no Auto Layout, no constraint passes per tick.
    UIView *panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.backgroundColor = [UIColor clearColor];
    panel.opaque = NO;
    panel.layer.cornerRadius = kPulsePanelCornerRadius;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    panel.layer.masksToBounds = YES;
    panel.layer.borderWidth = 0.8;
    panel.layer.shouldRasterize = YES;
    panel.layer.rasterizationScale = [UIScreen mainScreen].scale;
    panel.userInteractionEnabled = NO;
    panel.hidden = YES;
    [self.view addSubview:panel];
    _panelView = panel;

    UIFont *font = PulsePanelFont();
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
        row.userInteractionEnabled = NO;

        UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
        title.text = [NSString stringWithFormat:@"%@:", kPulseMetricTitles[i]];
        title.font = font;
        title.numberOfLines = 1;
        title.lineBreakMode = NSLineBreakByClipping;
        title.backgroundColor = [UIColor clearColor];
        title.opaque = NO;
        [row addSubview:title];

        UILabel *value = [[UILabel alloc] initWithFrame:CGRectZero];
        value.font = font;
        value.numberOfLines = 1;
        value.textAlignment = NSTextAlignmentRight;
        value.backgroundColor = [UIColor clearColor];
        value.opaque = NO;
        [row addSubview:value];

        PulseSparklineView *sparkline = [[PulseSparklineView alloc] initWithFrame:CGRectZero];
        sparkline.hidden = YES;
        [row addSubview:sparkline];

        [panel addSubview:row];
        [_rows addObject:row];
        [_titleLabels addObject:title];
        [_valueLabels addObject:value];
        [_sparklines addObject:sparkline];
    }

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    pan.enabled = NO;
    [panel addGestureRecognizer:pan];
    _panGesture = pan;

    // --- net_graph: one monospace label, no background, no border, no blur, non-interactive.
    UIView *ngContainer = [[UIView alloc] initWithFrame:CGRectZero];
    ngContainer.backgroundColor = [UIColor clearColor];
    ngContainer.opaque = NO;
    ngContainer.userInteractionEnabled = NO;
    ngContainer.hidden = YES;
    [self.view addSubview:ngContainer];
    _netGraphContainer = ngContainer;

    UILabel *ngLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    ngLabel.font = PulseNetGraphFont(12.0);
    ngLabel.numberOfLines = 1;
    ngLabel.lineBreakMode = NSLineBreakByClipping;
    ngLabel.textAlignment = NSTextAlignmentLeft;
    ngLabel.backgroundColor = [UIColor clearColor];
    ngLabel.opaque = NO;
    ngLabel.userInteractionEnabled = NO;
    ngLabel.textColor = [UIColor whiteColor];
    ngLabel.layer.shadowColor = [UIColor blackColor].CGColor;
    ngLabel.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    ngLabel.layer.shadowRadius = 1.5;
    ngLabel.layer.shadowOpacity = 0.95;
    // No rasterization here: the text changes several times per second, so a cached bitmap would be
    // re-rendered on every update anyway. The shadow is a single cheap CALayer, not offscreen compositing.
    [ngContainer addSubview:ngLabel];
    _netGraphLabel = ngLabel;

    [self updateThemeColors];
    [self refreshAllLabels];
}

#pragma mark - Theme

- (void)updateThemeColors {
    BOOL dark = NO;
    if ([_themeName isEqualToString:@"light"]) {
        dark = NO;
    } else if ([_themeName isEqualToString:@"dark"]) {
        dark = YES;
    } else {
        dark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    }
    _themeIsDark = dark;

    if (dark) {
        _panelView.backgroundColor = [UIColor colorWithWhite:0.055 alpha:0.88];
        _panelView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        _accentColor = [UIColor colorWithRed:0.24 green:0.84 blue:1.0 alpha:1.0];
        _primaryTextColor = [UIColor colorWithWhite:0.99 alpha:1.0];
        _secondaryTextColor = [UIColor colorWithWhite:0.72 alpha:1.0];
    } else {
        _panelView.backgroundColor = [UIColor colorWithWhite:0.98 alpha:0.90];
        _panelView.layer.borderColor = [UIColor colorWithWhite:0.0 alpha:0.12].CGColor;
        _accentColor = [UIColor colorWithRed:0.0 green:0.44 blue:0.74 alpha:1.0];
        _primaryTextColor = [UIColor colorWithWhite:0.05 alpha:1.0];
        _secondaryTextColor = [UIColor colorWithWhite:0.32 alpha:1.0];
    }
    for (UILabel *label in _titleLabels) label.textColor = _secondaryTextColor;
    for (UILabel *label in _valueLabels) label.textColor = _primaryTextColor;
    for (PulseSparklineView *sparkline in _sparklines) sparkline.lineColor = _accentColor;
}

#pragma mark - Labels

- (void)refreshAllLabels {
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        [_lastValues replaceObjectAtIndex:i withObject:@""];
        [self updateLabelsForMetric:i];
    }
}

- (void)updateLabelsForMetric:(NSUInteger)index {
    if (index >= PulseMetricCount || index >= _valueLabels.count) return;
    UILabel *value = [_valueLabels objectAtIndex:index];
    if (!_showMetric[index]) {
        if (value.text.length) value.text = nil;
        return;
    }
    NSString *string = PulseFormatMetricValue(index, _latestValues[index], _latestValid[index]);
    if ([_lastValues[index] isEqualToString:string]) {
        return;                                  // no touch of UIKit state when the digits did not change
    }
    [_lastValues replaceObjectAtIndex:index withObject:string];
    value.text = string;
}

#pragma mark - net_graph

- (void)layoutNetGraph {
    if (!_netGraphLabel || !_netGraphContainer) return;
    CGRect bounds = self.view.bounds;
    if (CGRectIsEmpty(bounds)) return;
    UIEdgeInsets safe = self.view.safeAreaInsets;

    CGFloat sideInset = MAX(safe.left, 4.0) + 6.0;
    CGFloat available = MAX(bounds.size.width - sideInset * 2.0, 1.0);
    NSArray<NSString *> *parts = _netGraphParts ?: @[];
    NSString *single = [parts componentsJoinedByString:@"  "];

    NSString *text = single;
    CGFloat fontSize = 12.0;
    NSInteger lineCount = 1;
    BOOL fits = NO;
    for (NSNumber *candidate in @[@12.0, @11.0, @10.0]) {
        UIFont *font = PulseNetGraphFont(candidate.doubleValue);
        if ([single sizeWithAttributes:@{NSFontAttributeName: font}].width <= available) {
            fontSize = candidate.doubleValue;
            fits = YES;
            break;
        }
    }
    if (!fits && parts.count > 1) {                    // two balanced lines at the smallest size
        NSUInteger split = (parts.count + 1) / 2;
        NSString *first = [[parts subarrayWithRange:NSMakeRange(0, split)] componentsJoinedByString:@"  "];
        NSString *second = [[parts subarrayWithRange:NSMakeRange(split, parts.count - split)] componentsJoinedByString:@"  "];
        text = [NSString stringWithFormat:@"%@\n%@", first, second];
        fontSize = 10.0;
        lineCount = 2;
    }

    UIFont *font = PulseNetGraphFont(fontSize);
    if (![_netGraphLabel.text isEqualToString:text]) {
        _netGraphLabel.text = text;
    }
    _netGraphLabel.font = font;
    _netGraphLabel.numberOfLines = lineCount;

    CGFloat lineHeight = ceil(font.lineHeight);
    CGFloat totalHeight = lineHeight * (CGFloat)lineCount + (CGFloat)(lineCount - 1);
    CGFloat topY = safe.top + 6.0;
    CGFloat bottomY = bounds.size.height - (safe.bottom > 0.0 ? safe.bottom : 0.0) - totalHeight - 4.0;
    if (bottomY < topY) bottomY = topY;

    CGFloat y;
    if ([_positionName hasPrefix:@"bottom"]) {
        y = bottomY;
    } else if ([_positionName isEqualToString:@"topCenter"]) {
        y = (topY + bottomY) * 0.5;                    // mid
    } else if ([_positionName hasPrefix:@"top"]) {
        y = topY;
    } else {                                           // custom: free vertical position
        y = topY + fminf(fmaxf(_customY, 0.0), 1.0) * (bottomY - topY);
    }

    _netGraphContainer.frame = CGRectMake(0.0, y, bounds.size.width, totalHeight);
    _netGraphLabel.frame = CGRectMake(sideInset, 0.0, available, totalHeight);
}

- (void)updateNetGraphText {
    if (!_netGraphLabel) return;
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:PulseMetricCount];
    for (NSUInteger k = 0; k < PulseMetricCount; k++) {
        NSUInteger i = kPulseNetGraphOrder[k];
        if (!_showMetric[i]) continue;
        NSString *value = PulseFormatMetricValue(i, _latestValues[i], _latestValid[i]);
        if (i == PulseMetricPing && !_latestValid[i]) {
            value = (_lastNetworkStatus == PulseNetworkStatusOffline) ? @"--" : @"...";
        }
        [parts addObject:[NSString stringWithFormat:@"%@ %@", kPulseNetGraphTitles[i], value]];
    }
    if (_lastNetworkStatus == PulseNetworkStatusCellular) {
        [parts addObject:@"LTE"];
    }
    _netGraphParts = parts;
    [self layoutNetGraph];
}

#pragma mark - Apply settings

- (void)applyEnabledState {
    if (!_panelView) (void)self.view;
    if (!_panelView) return;
    [self setOverlayActive:[_store boolForKey:@"enabled"]];
}

- (void)refreshEnabledState {
    if (!_panelView) return;
    [self applySettings];
    [self applyEnabledState];
}

- (void)pulseSettingsChanged {
    [[PulseStore sharedStore] reload];
    if (!_panelView) return;
    [self applySettings];
    [self applyEnabledState];
}

// Monospaced digits: width of any digit is identical, so a worst-case template gives the column width once.
- (CGFloat)measureLabelColumnWidth {
    UIFont *font = PulsePanelFont();
    static NSString * const kPulseWorstValues[PulseMetricCount] = {
        @"888", @"88.8°C", @"100%", @"100%", @"88.8 ms", @"888", @"888", @"100%", @"88.8MB/s", @"88.8MB/s", @"8888ms"
    };
    CGFloat maxWidth = 0.0;
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        if (!_showMetric[i]) continue;
        NSString *worst = [NSString stringWithFormat:@"%@: %@", kPulseMetricTitles[i], kPulseWorstValues[i]];
        CGFloat width = ceil([worst sizeWithAttributes:@{NSFontAttributeName: font}].width) + 1.0;
        if (width > maxWidth) maxWidth = width;
    }
    return maxWidth;
}

- (void)layoutRows {
    CGFloat padding = kPulsePanelPadding;
    CGFloat y = padding;
    CGFloat labelWidth = _labelColumnWidth;
    CGFloat graphWidth = _hasAnyVisibleGraph ? (kPulseGraphWidth + kPulseLabelGap) : 0.0;
    CGFloat rowWidth = labelWidth + graphWidth;
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        UIView *row = _rows[i];
        if (!_showMetric[i]) {
            row.frame = CGRectZero;
            row.hidden = YES;
            continue;
        }
        row.hidden = NO;
        row.frame = CGRectMake(padding, y, rowWidth, kPulseRowHeight);
        _titleLabels[i].frame = CGRectMake(0.0, 0.0, labelWidth, kPulseRowHeight);
        BOOL graph = _graphMetric[i];
        _sparklines[i].hidden = !graph;
        if (graph) {
            _valueLabels[i].frame = CGRectMake(0.0, 0.0, labelWidth - kPulseLabelGap, kPulseRowHeight);
            CGFloat sparkX = labelWidth + kPulseLabelGap;
            _sparklines[i].frame = CGRectMake(sparkX, (kPulseRowHeight - kPulseGraphHeight) * 0.5, kPulseGraphWidth, kPulseGraphHeight);
        } else {
            _valueLabels[i].frame = CGRectMake(0.0, 0.0, labelWidth, kPulseRowHeight);
            _sparklines[i].frame = CGRectZero;
        }
        y += kPulseRowHeight;
    }
}

- (void)applySettings {
    if (!_panelView) (void)self.view;
    if (!_panelView) return;

    NSString *theme = [[_store stringForKey:@"theme"] ?: @"auto" stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([theme isEqualToString:@"netgraph"] || [theme isEqualToString:@"Net Graph"]) theme = @"net_graph";
    NSString *position = [_store stringForKey:@"position"] ?: @"topLeft";
    CGFloat scale = [_store floatForKey:@"scale"];
    if (!isfinite(scale) || scale < 0.5) scale = 0.5;
    if (scale > 1.2) scale = 1.2;
    CGFloat customX = [_store floatForKey:@"customX"];
    CGFloat customY = [_store floatForKey:@"customY"];
    if (!isfinite(customX)) customX = 0.5;
    if (!isfinite(customY)) customY = 0.5;
    customX = fminf(fmaxf(customX, 0.0), 1.0);
    customY = fminf(fmaxf(customY, 0.0), 1.0);

    BOOL wasNetGraph = _isNetGraphMode;
    BOOL themeChanged = ![_themeName isEqualToString:theme];
    _themeName = theme;
    _positionName = position;
    _scale = scale;
    _customX = customX;
    _customY = customY;
    _isNetGraphMode = [theme isEqualToString:@"net_graph"] && theme.length > 0;

    _visibleCount = 0;
    _hasAnyVisibleGraph = NO;
    BOOL active[PulseMetricCount];
    memset(active, 0, sizeof(active));
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        BOOL show = [_store boolForKey:kPulseShowKeys[i]];
        BOOL graph = [_store boolForKey:kPulseGraphKeys[i]];
        _showMetric[i] = show;
        _graphMetric[i] = graph;
        if (show) {
            _visibleCount++;
            if (graph) _hasAnyVisibleGraph = YES;
        }
        active[i] = show;   // strictly follow the user's toggles in every theme
    }
    [_metrics setActiveMetrics:active];

    if (themeChanged || wasNetGraph != _isNetGraphMode) {
        [self updateThemeColors];
        [_lastValues removeAllObjects];
        for (NSUInteger i = 0; i < PulseMetricCount; i++) [_lastValues addObject:@""];
        [self refreshAllLabels];
    }

    _labelColumnWidth = [self measureLabelColumnWidth];
    CGFloat contentWidth = _labelColumnWidth + (_hasAnyVisibleGraph ? (kPulseGraphWidth + kPulseLabelGap) : 0.0);
    CGFloat panelWidth = kPulsePanelPadding * 2.0 + MAX(contentWidth, 24.0);
    CGFloat contentHeight = _visibleCount > 0 ? (CGFloat)_visibleCount * kPulseRowHeight : 0.0;
    CGFloat panelHeight = contentHeight + kPulsePanelPadding * 2.0;

    _panelView.hidden = _isNetGraphMode || !_overlayActive;
    _netGraphContainer.hidden = !_isNetGraphMode || !_overlayActive;

    if (_isNetGraphMode) {
        _panelView.frame = CGRectZero;
        [_sparklines makeObjectsPerformSelector:@selector(setHidden:) withObject:@YES];
        [self updateNetGraphText];
        [self layoutNetGraph];
    } else {
        _panelView.transform = CGAffineTransformIdentity;
        _panelView.bounds = CGRectMake(0.0, 0.0, panelWidth, panelHeight);
        _panelView.transform = CGAffineTransformMakeScale(_scale, _scale);
        [self layoutRows];
        double ordered[kPulseHistoryCapacity];
        for (NSUInteger i = 0; i < PulseMetricCount; i++) {
            if (_showMetric[i] && _graphMetric[i]) {
                NSUInteger count = PulseHistoryCopyOrdered(&_histories[i], ordered);
                [_sparklines[i] updateWithValues:ordered count:count];
            }
        }
        [self updatePanelPosition];
    }

    BOOL isCustom = !_isNetGraphMode && [position isEqualToString:@"custom"];
    _panGesture.enabled = isCustom;
    _panelView.userInteractionEnabled = isCustom;
    if (!isCustom) _isDragging = NO;

    [self syncWindowInteraction];
}

#pragma mark - Activation

- (void)setOverlayActive:(BOOL)active {
    _overlayActive = active;
    if (!_panelView) (void)self.view;
    _panelView.hidden = _isNetGraphMode || !active;
    _netGraphContainer.hidden = !_isNetGraphMode || !active;
    if (active) {
        [self applySettings];
        if (!_metrics.isRunning) [_metrics start];
    } else {
        [_metrics stop];
        _isDragging = NO;
    }
    [self syncWindowInteraction];
}

- (void)syncWindowInteraction {
    if (![self.view.window isKindOfClass:[PulseOverlayWindow class]]) return;
    PulseOverlayWindow *window = (PulseOverlayWindow *)self.view.window;
    window.panelView = _panelView;
    window.panelInteractionEnabled = _overlayActive && !_isNetGraphMode && [_positionName isEqualToString:@"custom"];
}

#pragma mark - Geometry

- (void)updatePanelPosition {
    if (!_panelView || !_panelView.superview || _isNetGraphMode) return;
    CGRect bounds = self.view.bounds;
    if (CGRectIsEmpty(bounds)) return;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat visualWidth = _panelView.bounds.size.width * _scale;
    CGFloat visualHeight = _panelView.bounds.size.height * _scale;
    CGFloat margin = kPulsePanelMargin;

    CGFloat left = safe.left + margin;
    CGFloat right = bounds.size.width - safe.right - margin;
    CGFloat top = safe.top + margin;
    CGFloat bottom = bounds.size.height - safe.bottom - margin;
    if (right < left) { CGFloat mid = bounds.size.width * 0.5; left = mid; right = mid; }
    if (bottom < top) { CGFloat mid = bounds.size.height * 0.5; top = mid; bottom = mid; }

    CGFloat centerX, centerY;
    if ([_positionName isEqualToString:@"topLeft"]) {
        centerX = left + visualWidth * 0.5; centerY = top + visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"topRight"]) {
        centerX = right - visualWidth * 0.5; centerY = top + visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"bottomLeft"]) {
        centerX = left + visualWidth * 0.5; centerY = bottom - visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"bottomRight"]) {
        centerX = right - visualWidth * 0.5; centerY = bottom - visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"topCenter"]) {
        centerX = (left + right) * 0.5; centerY = top + visualHeight * 0.5;
    } else if ([_positionName isEqualToString:@"bottomCenter"]) {
        centerX = (left + right) * 0.5; centerY = bottom - visualHeight * 0.5;
    } else {
        CGFloat spanX = (right - left) - visualWidth;
        CGFloat spanY = (bottom - top) - visualHeight;
        centerX = spanX > 0.0 ? left + _customX * spanX + visualWidth * 0.5 : (left + right) * 0.5;
        centerY = spanY > 0.0 ? top + _customY * spanY + visualHeight * 0.5 : (top + bottom) * 0.5;
    }

    CGFloat minX = left + visualWidth * 0.5, maxX = right - visualWidth * 0.5;
    centerX = (maxX >= minX) ? fminf(fmaxf(centerX, minX), maxX) : (left + right) * 0.5;
    CGFloat minY = top + visualHeight * 0.5, maxY = bottom - visualHeight * 0.5;
    centerY = (maxY >= minY) ? fminf(fmaxf(centerY, minY), maxY) : (top + bottom) * 0.5;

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
    _customX = spanX > 0.0 ? fminf(fmaxf(((center.x - visualWidth * 0.5) - left) / spanX, 0.0), 1.0) : 0.5;
    _customY = spanY > 0.0 ? fminf(fmaxf(((center.y - visualHeight * 0.5) - top) / spanY, 0.0), 1.0) : 0.5;
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    if (![_positionName isEqualToString:@"custom"]) return;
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
    } else {
        _isDragging = NO;
        [self updatePanelPosition];
    }
}

- (void)refreshLayout {
    if (!_panelView) return;
    UIWindow *window = self.view.window;
    if (window && !CGRectIsEmpty(window.bounds) && !CGRectEqualToRect(self.view.bounds, window.bounds)) {
        self.view.frame = window.bounds;
    }
    if (_isNetGraphMode) {
        [self layoutNetGraph];
    } else if (!_isDragging) {
        [self updatePanelPosition];
    }
    [self syncWindowInteraction];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIWindow *window = self.view.window;
    if (window && !CGRectIsEmpty(window.bounds) && !CGRectEqualToRect(self.view.bounds, window.bounds)) {
        self.view.frame = window.bounds;
    }
    if (_isNetGraphMode) {
        [self layoutNetGraph];
    } else if (!_isDragging) {
        [self updatePanelPosition];
    }
    [self syncWindowInteraction];
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    if (_isNetGraphMode) [self layoutNetGraph];
    else if (!_isDragging) [self updatePanelPosition];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self applyEnabledState];
    [self syncWindowInteraction];
    [self refreshLayout];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak typeof(self) weakSelf = self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [weakSelf refreshLayout];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [weakSelf refreshLayout];
    }];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (!_themeName || [_themeName isEqualToString:@"auto"]) {
        if (previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
            [self updateThemeColors];
        }
    }
    [self refreshLayout];
}

#pragma mark - Metrics delegate (work queue!)

- (void)pulseMetrics:(PulseMetrics *)metrics
     didUpdateValues:(const double *)values
               valid:(const BOOL *)valid
       networkStatus:(PulseNetworkStatus)status {
    PulseSnapshot snapshot;
    memcpy(snapshot.values, values, sizeof(snapshot.values));
    memcpy(snapshot.valid, valid, sizeof(snapshot.valid));
    snapshot.status = status;
    NSData *payload = [NSData dataWithBytes:&snapshot length:sizeof(snapshot)];

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        PulseOverlayViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        PulseSnapshot decoded;
        [payload getBytes:&decoded length:sizeof(decoded)];
        [strongSelf consumeValues:decoded.values valid:decoded.valid status:decoded.status];
    });
}

- (void)consumeValues:(const double *)values valid:(const BOOL *)valid status:(PulseNetworkStatus)status {
    _lastNetworkStatus = status;
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        _latestValues[i] = values[i];
        BOOL isValueValid = valid[i];
        _latestValid[i] = isValueValid;
        if (!_showMetric[i]) continue;
        if (!isValueValid) {
            _lastPushedValid[i] = NO;
        }
    }

    if (_isNetGraphMode) {
        [self updateNetGraphText];
        return;
    }

    BOOL changed = NO;
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        if (!_showMetric[i]) continue;
        [self updateLabelsForMetric:i];
        double historyValue = valid[i] ? values[i] : NAN;
        PulseHistoryPush(&_histories[i], historyValue);
        if (_graphMetric[i]) changed = YES;
    }
    if (!changed) return;

    double ordered[kPulseHistoryCapacity];
    for (NSUInteger i = 0; i < PulseMetricCount; i++) {
        if (!_showMetric[i] || !_graphMetric[i]) continue;
        NSUInteger count = PulseHistoryCopyOrdered(&_histories[i], ordered);
        [_sparklines[i] updateWithValues:ordered count:count];
    }
}

@end
