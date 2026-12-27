// Menu.m - iOS overlay menu UI recreation (layout matched to reference).
// UI only: controls keep local state, nothing is connected to any game.
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import "MenuData.h"
#import "MenuAssets.h"
#import <CoreText/CoreText.h>

static UIColor *C(CGFloat r, CGFloat g, CGFloat b) {
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1.0];
}
static UIColor *Accent(void) { return C(158, 202, 42); }

@interface GSMMenuView : UIView
@property (nonatomic, strong) UIScrollView *contentView;
@property (nonatomic, strong) NSMutableArray<UIButton *> *tabButtons;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *toggleState;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *sliderState;
@property (nonatomic, assign) NSInteger selectedTab;
@end

@implementation GSMMenuView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _tabButtons = [NSMutableArray array];
    _toggleState = [NSMutableDictionary dictionary];
    _sliderState = [NSMutableDictionary dictionary];
    _selectedTab = 4; // misc, like the reference screenshot

    self.backgroundColor = C(12, 12, 12);
    self.layer.borderWidth = 1;
    self.layer.borderColor = C(48, 48, 48).CGColor;
    self.clipsToBounds = YES;

    // Rainbow gradient line along the top edge
    CAGradientLayer *rainbow = [CAGradientLayer layer];
    rainbow.frame = CGRectMake(7, 7, frame.size.width - 14, 2);
    rainbow.startPoint = CGPointMake(0, 0.5);
    rainbow.endPoint = CGPointMake(1, 0.5);
    rainbow.colors = @[(id)C(55, 177, 218).CGColor, (id)C(204, 70, 205).CGColor,
                       (id)C(204, 227, 53).CGColor];
    [self.layer addSublayer:rainbow];

    // Drag from the top strip
    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self addGestureRecognizer:pan];

    // Left icon tab column: icon-font glyphs from F100rwater/skeetMenu
    // specs: {font index, glyph, px} per tab (menu_tabbar.cpp IconSpec)
    static const int kIconFont[8] = {0, 0, 1, 2, 3, 0, 2, 4};
    static const unichar kIconGlyph[8] = {'A', 'G', 0xE904, 0xE900, 0xE903, 'E', 0xE901, 0xE902};
    static const float kIconPx[8] = {56, 53, 55, 50, 60, 53, 55, 62};
    CGFloat colW = 74, tabH = 60;
    for (NSInteger i = 0; i < 8; i++) {
        UIButton *tab = [UIButton buttonWithType:UIButtonTypeCustom];
        tab.frame = CGRectMake(6, 18 + i * tabH, colW - 6, tabH);
        tab.tag = i;
        NSData *fd = [[NSData alloc] initWithBase64EncodedString:GSMIconFontBase64(kIconFont[i]) options:0];
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)fd);
        CGFontRef cgFont = CGFontCreateWithDataProvider(provider);
        CTFontRef ctFont = CTFontCreateWithGraphicsFont(cgFont, kIconPx[i] * 0.82, NULL, NULL);
        tab.titleLabel.font = (__bridge UIFont *)ctFont;
        [tab setTitle:[NSString stringWithCharacters:&kIconGlyph[i] length:1] forState:UIControlStateNormal];
        [tab addTarget:self action:@selector(selectTab:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:tab];
        [self.tabButtons addObject:tab];
        CFRelease(ctFont); CFRelease(cgFont); CFRelease(provider);
    }
    UIView *divider = [[UIView alloc] initWithFrame:CGRectMake(colW, 4, 1, frame.size.height - 8)];
    divider.backgroundColor = C(38, 38, 38);
    divider.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    [self addSubview:divider];

    _contentView = [[UIScrollView alloc]
        initWithFrame:CGRectMake(colW + 14, 16, frame.size.width - colW - 28, frame.size.height - 28)];
    _contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _contentView.showsVerticalScrollIndicator = YES;
    [self addSubview:_contentView];

    UIView *grip = [[UIView alloc] initWithFrame:CGRectMake(frame.size.width - 18, frame.size.height - 18, 18, 18)];
    grip.backgroundColor = C(60, 60, 60);
    grip.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    [grip addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleResize:)]];
    [self addSubview:grip];

    [self rebuildContent];
    return self;
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint loc = [pan locationInView:self];
    if (pan.state == UIGestureRecognizerStateBegan && loc.y > 28 && loc.x > 60) {
        pan.enabled = NO; pan.enabled = YES; return;
    }
    CGPoint d = [pan translationInView:self.superview];
    self.center = CGPointMake(self.center.x + d.x, self.center.y + d.y);
    [pan setTranslation:CGPointZero inView:self.superview];
}

- (void)handleResize:(UIPanGestureRecognizer *)pan {
    CGPoint d = [pan translationInView:self.superview];
    CGRect f = self.frame;
    f.size.width = MAX(520, MIN(900, f.size.width + d.x));
    f.size.height = MAX(420, MIN(760, f.size.height + d.y));
    self.frame = f;
    [pan setTranslation:CGPointZero inView:self.superview];
    self.contentView.frame = CGRectMake(86, 16, f.size.width - 100, f.size.height - 28);
    [self rebuildContent];
}

- (void)selectTab:(UIButton *)sender {
    CGFloat dir = sender.tag > self.selectedTab ? 1 : -1;
    self.selectedTab = sender.tag;
    self.contentView.contentOffset = CGPointZero;
    [self rebuildContent];
    self.contentView.transform = CGAffineTransformMakeTranslation(0, dir * 600);
    self.contentView.alpha = 0;
    [UIView animateWithDuration:0.1 delay:0 options:UIViewAnimationOptionCurveLinear animations:^{
        self.contentView.transform = CGAffineTransformIdentity;
        self.contentView.alpha = 1;
    } completion:nil];
}

- (UILabel *)makeLabel:(NSString *)text x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(x, y, w, 16)];
    label.text = text;
    label.textColor = C(175, 175, 175);
    label.font = [UIFont fontWithName:@"Verdana" size:11];
    [self.contentView addSubview:label];
    return label;
}

- (CGFloat)addCheckbox:(NSString *)key title:(NSString *)title x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w {
    BOOL on = self.toggleState[key].boolValue;
    UIButton *box = [UIButton buttonWithType:UIButtonTypeSystem];
    box.frame = CGRectMake(x, y + 3, 9, 9);
    box.backgroundColor = on ? Accent() : C(30, 30, 30);
    box.layer.borderWidth = 1;
    box.layer.borderColor = C(60, 60, 60).CGColor;
    box.accessibilityIdentifier = key;
    [box addTarget:self action:@selector(toggleTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:box];
    UILabel *label = [self makeLabel:title x:x + 16 y:y w:w - 16];
    if (on) label.textColor = C(215, 215, 215);
    return y + 18;
}

- (void)toggleTapped:(UIButton *)sender {
    NSString *key = sender.accessibilityIdentifier;
    self.toggleState[key] = @(!self.toggleState[key].boolValue);
    [self rebuildContent];
}

- (CGFloat)addSlider:(NSString *)key title:(NSString *)title min:(float)min max:(float)max
                   x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w {
    NSNumber *stored = self.sliderState[key];
    float value = stored ? stored.floatValue : min;
    UILabel *label = [self makeLabel:[NSString stringWithFormat:@"%@  %.0f", title, value] x:x y:y w:w];
    label.accessibilityIdentifier = [key stringByAppendingString:@"_label"];
    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(x, y + 14, w, 18)];
    slider.minimumValue = min;
    slider.maximumValue = max;
    slider.value = value;
    slider.minimumTrackTintColor = Accent();
    slider.maximumTrackTintColor = C(28, 28, 28);
    slider.thumbTintColor = C(90, 90, 90);
    slider.accessibilityIdentifier = key;
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:slider];
    return y + 30;
}

- (void)sliderChanged:(UISlider *)sender {
    self.sliderState[sender.accessibilityIdentifier] = @(sender.value);
    for (UIView *sub in self.contentView.subviews) {
        if ([sub isKindOfClass:[UILabel class]] &&
            [sub.accessibilityIdentifier isEqualToString:
                [sender.accessibilityIdentifier stringByAppendingString:@"_label"]]) {
            NSString *base = [((UILabel *)sub).text componentsSeparatedByString:@"  "][0];
            ((UILabel *)sub).text = [NSString stringWithFormat:@"%@  %.0f", base, sender.value];
        }
    }
}

- (CGFloat)addValueRow:(NSString *)kind title:(NSString *)title x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w {
    if ([kind isEqualToString:@"button"]) {
        UILabel *btn = [[UILabel alloc] initWithFrame:CGRectMake(x, y, w, 24)];
        btn.text = title;
        btn.textAlignment = NSTextAlignmentCenter;
        btn.textColor = C(180, 180, 180);
        btn.font = [UIFont fontWithName:@"Verdana" size:11];
        btn.backgroundColor = C(28, 28, 28);
        btn.layer.borderWidth = 1;
        btn.layer.borderColor = C(52, 52, 52).CGColor;
        [self.contentView addSubview:btn];
        return y + 33;
    }
    [self makeLabel:title x:x y:y w:w];
    if ([kind isEqualToString:@"label"]) return y + 20;
    // combo / multi / listbox / textbox / color: dropdown-style box below the name
    UILabel *box = [[UILabel alloc] initWithFrame:CGRectMake(x, y + 17, w, 20)];
    box.text = @"  -";
    box.textColor = C(180, 180, 180);
    box.font = [UIFont fontWithName:@"Verdana" size:11];
    box.backgroundColor = C(24, 24, 24);
    box.layer.borderWidth = 1;
    box.layer.borderColor = C(48, 48, 48).CGColor;
    [self.contentView addSubview:box];
    return y + 40;
}


// Section grid from F100rwater/skeetMenu pages_data.cpp (gx,gy,gw,gh,a5,a6)
static const float kGrid[8][4][6] = {
    {{0,0,3,0,0,0},{0,1,3,9,24,0},{6,0,3,10,0,0},{0,0,0,0,0,0}},
    {{0,0,3,10,0,0},{6,0,3,6,0,0},{6,8,3,2,0,0},{0,0,0,0,0,0}},
    {{0,0,9,0,0,7.804},{0,2,3,8,-7,0},{6,2,3,5,-7,17},{6,9,3,1,-14,0}},
    {{0,0,9,0,0,7.804},{0,2,3,8,-7,0},{6,2,3,8,-7,0},{0,0,0,0,0,0}},
    {{0,0,3,10,0,0},{6,0,3,7,0,0},{6,9,3,1,0,0},{0,0,0,0,0,0}},
    {{0,0,3,7,0,0},{0,9,3,1,0,0},{6,0,3,10,0,0},{0,0,0,0,0,0}},
    {{0,0,3,10,0,0},{6,0,3,1,0,0},{6,3,3,4,0,0},{6,9,3,1,0,0}},
    {{0,0,3,10,0,0},{6,0,3,10,0,0},{0,0,0,0,0,0},{0,0,0,0,0,0}},
};
- (CGRect)sectionRect:(NSInteger)index menuWidth:(CGFloat)mw {
    const float *g = kGrid[self.selectedTab][MIN(index, 3)];
    CGFloat W = mw - 128;
    CGFloat cellMin = (W - 2) * 0.2188679277896881;
    CGFloat step = (W - cellMin - 2) / 9;
    CGFloat x = 102 + g[0] * step;
    CGFloat y = 30 + g[1] * 43.8196 + g[4];
    CGFloat w = cellMin + g[2] * step;
    CGFloat h = g[3] == 0 ? 46 : 67.804 + g[3] * 43.8196 - g[4] - g[5];
    if (h < 33.902) h = 33.902;
    return CGRectMake(x - 87, y - 29, w, h);
}

- (void)rebuildContent {
    CGPoint offset = self.contentView.contentOffset;
    for (NSInteger i = 0; i < (NSInteger)self.tabButtons.count; i++) {
        BOOL active = (i == self.selectedTab);
        [self.tabButtons[i] setTitleColor:active ? UIColor.whiteColor : C(101, 101, 101)
                                 forState:UIControlStateNormal];
        self.tabButtons[i].backgroundColor = UIColor.clearColor;
    }
    for (UIView *sub in [self.contentView.subviews copy]) [sub removeFromSuperview];

    NSDictionary *tab = GSMMenuData()[self.selectedTab];
    CGFloat totalW = self.contentView.bounds.size.width;
    CGFloat menuW = self.bounds.size.width;
    NSInteger sectionIndex = 0;
    CGFloat maxBottom = 0;

    for (NSDictionary *section in tab[@"sections"]) {
        CGRect sr = [self sectionRect:sectionIndex++ menuWidth:menuW];
        CGFloat colW = sr.size.width;
        CGFloat x = sr.origin.x;
        CGFloat y = sr.origin.y;

        // Groupbox: bordered panel with the section title at its top-left.
        // Height is computed after laying out controls, so keep a placeholder.
        UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(x, y, colW, 10)];
        panel.backgroundColor = C(23, 23, 23);
        panel.layer.borderWidth = 1;
        panel.layer.borderColor = C(42, 42, 42).CGColor;
        [self.contentView addSubview:panel];

        UILabel *title = [self makeLabel:section[@"name"] x:x + 14 y:y - 7 w:colW - 28];
        title.font = [UIFont fontWithName:@"Verdana-Bold" size:11];
        title.textColor = C(205, 205, 205);
        title.backgroundColor = C(12, 12, 12);
        [title sizeToFit];
        title.frame = CGRectMake(x + 12, y - 7, title.frame.size.width + 6, 14);
        y += 16;

        if ([section[@"name"] isEqualToString:@"Weapon type"]) {
            NSData *wd = [[NSData alloc] initWithBase64EncodedString:GSMWeaponIconsBase64() options:0];
            UIImage *wstrip = [UIImage imageWithData:wd];
            CGFloat wx = x + 20, wy = y;
            int offset = 0;
            for (int wi = 0; wi < 12; wi++) {
                int ww = GSMWeaponIconWidths[wi];
                CGImageRef slice = CGImageCreateWithImageInRect(wstrip.CGImage, CGRectMake(offset, 0, ww, 48));
                UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage imageWithCGImage:slice]];
                CGImageRelease(slice);
                CGFloat iw = ww * 0.42;
                if (wx + iw > x + colW - 16) { wx = x + 20; wy += 24; }
                iv.frame = CGRectMake(wx, wy, iw, 20);
                iv.contentMode = UIViewContentModeScaleAspectFit;
                iv.alpha = wi == 0 ? 1.0 : 0.45;
                [self.contentView addSubview:iv];
                wx += iw + 8; offset += ww;
            }
            y = wy + 28;
        }
        for (NSString *spec in section[@"controls"]) {
            NSArray<NSString *> *parts = [spec componentsSeparatedByString:@"|"];
            NSString *kind = parts[0], *name = parts[1];
            NSString *key = [NSString stringWithFormat:@"%@/%@/%@", tab[@"name"], section[@"name"], name];
            CGFloat cx = x + 20, cw = MIN(200, colW - 100); if (cw < 120) cw = colW - 40;
            if ([kind isEqualToString:@"checkbox"]) {
                y = [self addCheckbox:key title:name x:cx y:y w:cw];
            } else if ([kind isEqualToString:@"slider"]) {
                y = [self addSlider:key title:name min:parts[2].floatValue max:parts[3].floatValue
                                  x:cx y:y w:cw];
            } else {
                y = [self addValueRow:kind title:name x:cx y:y w:cw];
            }
        }
        CGFloat panelH = MAX(sr.size.height, y + 8 - sr.origin.y);
        panel.frame = CGRectMake(x, sr.origin.y, colW, panelH);
        [self.contentView sendSubviewToBack:panel];
        maxBottom = MAX(maxBottom, sr.origin.y + panelH);
    }
    self.contentView.contentSize = CGSizeMake(totalW, maxBottom + 12);
    self.contentView.contentOffset = offset;
}

@end

static UIWindow *GSMKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows)
            if (window.isKeyWindow) return window;
    }
    return UIApplication.sharedApplication.windows.firstObject;
}

__attribute__((constructor))
static void GSMMenuInit(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIWindow *window = GSMKeyWindow();
        if (!window) return;
        CGRect bounds = window.bounds;
        CGFloat w = MIN(620, bounds.size.width - 16);
        CGFloat h = MIN(w * 564.0 / 669.0, bounds.size.height - 60);
        GSMMenuView *menu = [[GSMMenuView alloc]
            initWithFrame:CGRectMake((bounds.size.width - w) / 2, (bounds.size.height - h) / 2, w, h)];
        menu.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                                UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        menu.alpha = 0;
        [window addSubview:menu];
        [UIView animateWithDuration:0.1 animations:^{ menu.alpha = 1; }];

        UIButton *toggle = [UIButton buttonWithType:UIButtonTypeSystem];
        toggle.frame = CGRectMake(16, 60, 44, 44);
        toggle.backgroundColor = C(17, 17, 17);
        toggle.layer.cornerRadius = 22;
        toggle.layer.borderWidth = 1;
        toggle.layer.borderColor = Accent().CGColor;
        [toggle setTitle:@"≡" forState:UIControlStateNormal];
        [toggle setTitleColor:Accent() forState:UIControlStateNormal];
        toggle.titleLabel.font = [UIFont boldSystemFontOfSize:20];
        __weak GSMMenuView *weakMenu = menu;
        [toggle addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            weakMenu.hidden = !weakMenu.hidden;
            if (!weakMenu.hidden) [weakMenu.superview bringSubviewToFront:weakMenu];
        }] forControlEvents:UIControlEventTouchUpInside];
        [window addSubview:toggle];

        NSLog(@"[MenuDylib] menu UI loaded (UI only, no game features)");
    });
}
