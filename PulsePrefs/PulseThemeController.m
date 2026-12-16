#import "PulseThemeController.h"
#import <Preferences/PSSpecifier.h>
#import "PulseStore.h"

// The color scheme list is built here, in code, instead of relying on PSListItemsController reading
// validTitles/validValues out of Root.plist. On iOS 16 Preferences that indirection silently dropped
// the extra entries (net_graph never showed up), so the list is now owned by this controller.

typedef struct {
    __unsafe_unretained NSString *value;
    __unsafe_unretained NSString *title;
} PulseThemeEntry;

static const PulseThemeEntry kPulseThemes[] = {
    { @"dark",      @"Dark"      },
    { @"light",     @"Light"     },
    { @"auto",      @"Auto"      },
    { @"net_graph", @"Net Graph" },
};

@implementation PulseThemeController

- (instancetype)init {
    self = [super init];
    if (self) {
        [PulseStore addSettingsObserver:(id<PulseSettingsObserver>)self];
    }
    return self;
}

- (void)dealloc {
    [PulseStore removeSettingsObserver:(id<PulseSettingsObserver>)self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Color scheme";
}

- (void)pulseSettingsChanged {
    [[PulseStore sharedStore] reload];
    if (self.isViewLoaded) {
        [self reloadSpecifiers];
    }
}

- (NSMutableArray *)specifiers {
    if (_specifiers) {
        return _specifiers;
    }
    NSMutableArray *specs = [NSMutableArray array];

    PSSpecifier *group = [PSSpecifier groupSpecifierWithName:nil];
    [group setProperty:@"Overlay style. Net Graph renders CS:GO-style monospace text (FPS, CPU, RAM, temperature, network speed, ping) at the bottom of the screen without any background, blur or borders."
                forKey:@"footerText"];
    [specs addObject:group];

    NSUInteger count = sizeof(kPulseThemes) / sizeof(kPulseThemes[0]);
    for (NSUInteger i = 0; i < count; i++) {
        PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:kPulseThemes[i].title
                                                          target:self
                                                             set:NULL
                                                             get:NULL
                                                          detail:nil
                                                            cell:PSButtonCell
                                                            edit:nil];
        [row setProperty:kPulseThemes[i].value forKey:@"pulseTheme"];
        [row setProperty:@"selectTheme:" forKey:@"action"];
        [row setProperty:@(i) forKey:@"pulseIndex"];
        [specs addObject:row];
    }

    _specifiers = specs;
    return _specifiers;
}

- (void)selectTheme:(PSSpecifier *)sender {
    NSString *value = [sender propertyForKey:@"pulseTheme"];
    if (![value isKindOfClass:[NSString class]]) {
        return;
    }
    [[PulseStore sharedStore] setObject:value forKey:@"theme"];
    [self reloadSpecifiers];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    NSString *value = [spec propertyForKey:@"pulseTheme"];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *current = [[PulseStore sharedStore] stringForKey:@"theme"] ?: @"auto";
        if ([current isEqualToString:@"netgraph"] || [current isEqualToString:@"Net Graph"]) {
            current = @"net_graph";
        }
        BOOL selected = [current isEqualToString:value];
        cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        cell.textLabel.textColor = selected ? self.view.tintColor : [UIColor labelColor];
    }
    return cell;
}

@end
