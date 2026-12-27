// Menu.m - iOS overlay menu UI recreation, synced with the clickable preview.
// Data/icons/animations from F100rwater/skeetMenu (pages_data.cpp, theme,
// menu_tabbar.cpp, color.cpp, keybind.cpp). UI only: local state, no game hooks.
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#import "MenuData.h"
#import "MenuAssets.h"

static UIColor *C(CGFloat r, CGFloat g, CGFloat b) {
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1.0];
}
static UIColor *HexColor(NSString *hex) {
    unsigned v = 0;
    [[NSScanner scannerWithString:[hex stringByReplacingOccurrencesOfString:@"#" withString:@""]]
        scanHexInt:&v];
    return C((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF);
}
static NSString *ColorHex(UIColor *c) {
    CGFloat r, g, b, a;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"#%02x%02x%02x",
            (int)lround(r * 255), (int)lround(g * 255), (int)lround(b * 255)];
}
// ---------- liquid glass helpers ----------
static UIColor *GlassFill(CGFloat a) { return [UIColor colorWithWhite:1 alpha:a]; }
static UIColor *GlassStroke(CGFloat a) { return [UIColor colorWithWhite:1 alpha:a]; }
static UIVisualEffectView *AddGlass(UIView *parent, CGRect f, CGFloat radius, CGFloat tintAlpha) {
    UIVisualEffectView *blur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    blur.frame = f;
    blur.layer.cornerRadius = radius;
    blur.clipsToBounds = YES;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    blur.userInteractionEnabled = NO;
    UIView *tint = [[UIView alloc] initWithFrame:blur.bounds];
    tint.backgroundColor = [UIColor colorWithRed:0.04 green:0.05 blue:0.06 alpha:tintAlpha];
    tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [blur.contentView addSubview:tint];
    [parent insertSubview:blur atIndex:0];
    return blur;
}
// edge highlight: gradient stroke following rounded rect, caller keeps frame updated
static CAGradientLayer *EdgeHighlight(CGRect f, CGFloat radius) {
    CAGradientLayer *g = [CAGradientLayer layer];
    g.frame = f;
    g.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.65].CGColor,
                 (id)[UIColor colorWithWhite:1 alpha:0.08].CGColor,
                 (id)[UIColor colorWithWhite:1 alpha:0.35].CGColor];
    g.startPoint = CGPointMake(0, 0);
    g.endPoint = CGPointMake(1, 1);
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(f, 0.75, 0.75)
                                          cornerRadius:radius].CGPath;
    mask.fillColor = UIColor.clearColor.CGColor;
    mask.strokeColor = UIColor.whiteColor.CGColor;
    mask.lineWidth = 1.5;
    g.mask = mask;
    return g;
}
static void StyleGlassCard(UIView *v, CGFloat radius, CGFloat fillAlpha) {
    v.backgroundColor = GlassFill(fillAlpha);
    v.layer.cornerRadius = radius;
    v.layer.borderWidth = 1;
    v.layer.borderColor = GlassStroke(0.16).CGColor;
}
// Spring model from SpringMotion.cpp: omega = 2pi/response,
// stiffness = omega^2, damping = 2*zeta*omega (mass = 1).
static void LGSpring(UIView *v, CGFloat response, CGFloat zeta,
                     CGAffineTransform from, CGFloat fromAlpha) {
    CGFloat w = 2 * M_PI / MAX(response, 0.02);
    CASpringAnimation *t = [CASpringAnimation animationWithKeyPath:@"transform"];
    t.mass = 1; t.stiffness = w * w; t.damping = 2 * zeta * w;
    t.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(from)];
    t.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    t.duration = t.settlingDuration;
    [v.layer addAnimation:t forKey:@"lgTransform"];
    if (fromAlpha < 1) {
        CASpringAnimation *o = [CASpringAnimation animationWithKeyPath:@"opacity"];
        o.mass = 1; o.stiffness = w * w; o.damping = 2 * zeta * w;
        o.fromValue = @(fromAlpha); o.toValue = @1;
        o.duration = o.settlingDuration;
        [v.layer addAnimation:o forKey:@"lgOpacity"];
    }
    v.transform = CGAffineTransformIdentity;
    v.alpha = 1;
}
static void SpringTo(void (^anim)(void)) { // default SpringOptions{0.30, 0.75}
    [UIView animateWithDuration:0.55 delay:0 usingSpringWithDamping:0.75
          initialSpringVelocity:0 options:UIViewAnimationOptionCurveEaseOut
                     animations:anim completion:nil];
}
static NSArray<NSString *> *WeaponNames(void) {
    return @[@"Global", @"Auto Sniper", @"SSG 08", @"AWP",
             @"R8 Revolver", @"Desert Eagle", @"Pistol", @"Zeus"];
}
static const int kWeaponSprite[8] = {0, 6, 5, 7, 10, 9, 8, 11};

// ---------- square SV color picker (color.cpp: 180x175, SV 150x150) ----------
@interface GSMColorPicker : UIView
@property (nonatomic, assign) CGFloat hue, sat, val, alphaVal;
@property (nonatomic, copy) void (^onChange)(UIColor *);
@end
@implementation GSMColorPicker
- (instancetype)initWithFrame:(CGRect)f color:(UIColor *)c {
    self = [super initWithFrame:f];
    if (!self) return nil;
    CGFloat h, s, v, a;
    [c getHue:&h saturation:&s brightness:&v alpha:&a];
    _hue = h; _sat = s; _val = v; _alphaVal = a;
    self.backgroundColor = UIColor.clearColor;
    return self;
}
- (UIColor *)currentColor {
    return [UIColor colorWithHue:self.hue saturation:self.sat brightness:self.val alpha:self.alphaVal];
}
- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGRect sv = CGRectMake(5, 5, 150, 150);
    UIColor *hueColor = [UIColor colorWithHue:self.hue saturation:1 brightness:1 alpha:1];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGGradientRef g1 = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)@[
        (id)UIColor.whiteColor.CGColor, (id)hueColor.CGColor], NULL);
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, sv);
    CGContextDrawLinearGradient(ctx, g1, CGPointMake(5, 0), CGPointMake(155, 0), 0);
    CGGradientRef g2 = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)@[
        (id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)UIColor.blackColor.CGColor], NULL);
    CGContextDrawLinearGradient(ctx, g2, CGPointMake(0, 5), CGPointMake(0, 155), 0);
    CGContextRestoreGState(ctx);
    // hue bar
    CGRect hue = CGRectMake(160, 5, 15, 150);
    NSMutableArray *cols = [NSMutableArray array];
    for (int i = 0; i <= 6; i++)
        [cols addObject:(id)[UIColor colorWithHue:1.0 - i / 6.0 saturation:1 brightness:1 alpha:1].CGColor];
    CGGradientRef g3 = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, NULL);
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, hue);
    CGContextDrawLinearGradient(ctx, g3, CGPointMake(0, 5), CGPointMake(0, 155), 0);
    CGContextRestoreGState(ctx);
    // alpha bar
    CGRect ab = CGRectMake(5, 160, 150, 10);
    UIColor *solid = [UIColor colorWithHue:self.hue saturation:self.sat brightness:self.val alpha:1];
    CGGradientRef g4 = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)@[
        (id)[solid colorWithAlphaComponent:0].CGColor, (id)solid.CGColor], NULL);
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, ab);
    CGContextDrawLinearGradient(ctx, g4, CGPointMake(5, 0), CGPointMake(155, 0), 0);
    CGContextRestoreGState(ctx);
    CGGradientRelease(g1); CGGradientRelease(g2); CGGradientRelease(g3); CGGradientRelease(g4);
    CGColorSpaceRelease(cs);
    // borders + markers
    CGContextSetStrokeColorWithColor(ctx, C(12, 12, 12).CGColor);
    CGContextStrokeRect(ctx, sv); CGContextStrokeRect(ctx, hue); CGContextStrokeRect(ctx, ab);
    CGContextSetStrokeColorWithColor(ctx, UIColor.whiteColor.CGColor);
    CGFloat mx = 5 + self.sat * 150, my = 5 + (1 - self.val) * 150;
    CGContextStrokeRect(ctx, CGRectMake(mx - 3.5, my - 3.5, 7, 7));
    CGFloat hy = 5 + (1 - self.hue) * 150;
    CGContextStrokeRect(ctx, CGRectMake(160, hy - 1, 15, 2));
    CGFloat ax = 5 + self.alphaVal * 150;
    CGContextStrokeRect(ctx, CGRectMake(ax - 1, 160, 2, 10));
}
- (void)handleTouch:(UITouch *)t {
    CGPoint p = [t locationInView:self];
    if (CGRectContainsPoint(CGRectMake(0, 0, 158, 158), p)) {
        self.sat = MAX(0, MIN(1, (p.x - 5) / 150.0));
        self.val = 1 - MAX(0, MIN(1, (p.y - 5) / 150.0));
    } else if (p.x >= 158 && p.y < 158) {
        self.hue = 1 - MAX(0, MIN(1, (p.y - 5) / 150.0));
    } else if (p.y >= 158) {
        self.alphaVal = MAX(0, MIN(1, (p.x - 5) / 150.0));
    } else return;
    [self setNeedsDisplay];
    if (self.onChange) self.onChange([self currentColor]);
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self handleTouch:t.anyObject]; }
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self handleTouch:t.anyObject]; }
@end

// ---------- menu ----------
@interface GSMMenuView : UIView
@property (nonatomic, strong) UIScrollView *contentView;
@property (nonatomic, strong) NSMutableArray<UIButton *> *tabButtons;
@property (nonatomic, strong) NSMutableDictionary *checks, *sliders, *combos, *kbs, *colors, *weaponEnabled;
@property (nonatomic, assign) NSInteger selectedTab, vcat;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *weaponSel; // [rage, legit]
@property (nonatomic, strong) UIView *popup;
@property (nonatomic, strong) UIImage *weaponStrip;
@property (nonatomic, strong) UIVisualEffectView *glassBlur;
@property (nonatomic, strong) CAGradientLayer *edge;
@property (nonatomic, strong) UIView *railView, *panelView;
@property (nonatomic, strong) CAGradientLayer *panelEdge;
@property (nonatomic, assign) CGFloat uiScale;
@property (nonatomic, copy) void (^onTabChange)(NSInteger);
@property (nonatomic, copy) void (^onWatermarkChange)(void);
@end

@implementation GSMMenuView

- (UIColor *)accent { return HexColor(@"#a3d41f"); }
- (void)saveState {
    NSDictionary *st = @{@"tab": @(self.selectedTab), @"vcat": @(self.vcat),
        @"checks": self.checks, @"sliders": self.sliders, @"combos": self.combos,
        @"kbs": self.kbs, @"colors": self.colors, @"weaponEnabled": self.weaponEnabled,
        @"weaponSel": self.weaponSel};
    [[NSUserDefaults standardUserDefaults] setObject:st forKey:@"valentinoState"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
- (CGSize)targetLogicalSize {
    switch (self.selectedTab) {
        case 0: return CGSizeMake(683, 473);
        case 1: return CGSizeMake(683, self.vcat == 1 ? 360 : (self.vcat == 2 ? 461 : 531));
        case 2: return CGSizeMake(683, 360);
        case 3: return CGSizeMake(683, 531);
        default: return CGSizeMake(407, 391);
    }
}
- (void)applyLogicalSizeAnimated:(BOOL)animated {
    CGSize sz = [self targetLogicalSize];
    CGPoint c = self.center;
    void (^apply)(void) = ^{
        self.bounds = CGRectMake(0, 0, sz.width, sz.height);
        self.center = c;
        self.transform = CGAffineTransformMakeScale(self.uiScale, self.uiScale);
        self.panelView.frame = CGRectMake(114, 0, sz.width - 114, sz.height);
        self.glassBlur.frame = self.panelView.bounds;
        [self.panelEdge removeFromSuperlayer];
        self.panelEdge = EdgeHighlight(self.panelView.bounds, 24);
        [self.panelView.layer addSublayer:self.panelEdge];
        self.contentView.frame = CGRectMake(114, 0, sz.width - 114, sz.height);
    };
    if (animated) [UIView animateWithDuration:0.55 delay:0 usingSpringWithDamping:0.72
        initialSpringVelocity:0 options:UIViewAnimationOptionCurveEaseOut
        animations:apply completion:nil];
    else apply();
}
- (UIColor *)colorForKey:(NSString *)key {
    NSString *hex = self.colors[key];
    if (hex) return HexColor(hex);
    NSDictionary *def = @{@"MenuColor": @"#a3d41f", @"misc_log_dam_color": @"#a9d630",
                          @"misc_log_dam_taken_color": @"#fe6f6f", @"misc_log_miss_color": @"#fd6e6e"};
    return HexColor(def[key] ?: @"#ffffff");
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _tabButtons = [NSMutableArray array];
    _checks = [NSMutableDictionary dictionary];
    _sliders = [NSMutableDictionary dictionary];
    _combos = [NSMutableDictionary dictionary];
    _kbs = [NSMutableDictionary dictionary];
    _colors = [NSMutableDictionary dictionary];
    _weaponEnabled = [NSMutableDictionary dictionary];
    _weaponSel = [NSMutableArray arrayWithObjects:@0, @0, nil];
    _selectedTab = 2; // misc first run
    _vcat = 0;
    _uiScale = 0.82;
    NSDictionary *saved = [[NSUserDefaults standardUserDefaults] objectForKey:@"valentinoState"];
    if ([saved isKindOfClass:[NSDictionary class]]) {
        if ([saved[@"checks"] isKindOfClass:[NSDictionary class]])
            [_checks addEntriesFromDictionary:saved[@"checks"]];
        if ([saved[@"sliders"] isKindOfClass:[NSDictionary class]])
            [_sliders addEntriesFromDictionary:saved[@"sliders"]];
        if ([saved[@"combos"] isKindOfClass:[NSDictionary class]])
            [_combos addEntriesFromDictionary:saved[@"combos"]];
        if ([saved[@"kbs"] isKindOfClass:[NSDictionary class]])
            [_kbs addEntriesFromDictionary:saved[@"kbs"]];
        if ([saved[@"colors"] isKindOfClass:[NSDictionary class]])
            [_colors addEntriesFromDictionary:saved[@"colors"]];
        if ([saved[@"weaponEnabled"] isKindOfClass:[NSDictionary class]])
            [_weaponEnabled addEntriesFromDictionary:saved[@"weaponEnabled"]];
        if ([saved[@"weaponSel"] isKindOfClass:[NSArray class]] &&
            [saved[@"weaponSel"] count] >= 1)
            _weaponSel[0] = saved[@"weaponSel"][0];
        NSInteger t = [saved[@"tab"] integerValue];
        if (saved[@"tab"] && t >= 0 && t < 5) _selectedTab = t;
        NSInteger vc = [saved[@"vcat"] integerValue];
        if (vc >= 0 && vc < 3) _vcat = vc;
    }
    NSData *wd = [[NSData alloc] initWithBase64EncodedString:GSMWeaponIconsBase64() options:0];
    _weaponStrip = [UIImage imageWithData:wd];

    self.backgroundColor = UIColor.clearColor;
    _railView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 86, 336)];
    _railView.layer.cornerRadius = 26;
    _railView.layer.shadowColor = UIColor.blackColor.CGColor;
    _railView.layer.shadowOpacity = 0.45;
    _railView.layer.shadowRadius = 24;
    _railView.layer.shadowOffset = CGSizeMake(0, 10);
    AddGlass(_railView, _railView.bounds, 26, 0.38);
    [_railView.layer addSublayer:EdgeHighlight(_railView.bounds, 26)];
    [self addSubview:_railView];
    _panelView = [[UIView alloc] initWithFrame:CGRectMake(114, 0, frame.size.width - 114, frame.size.height)];
    _panelView.layer.cornerRadius = 24;
    _panelView.layer.shadowColor = UIColor.blackColor.CGColor;
    _panelView.layer.shadowOpacity = 0.45;
    _panelView.layer.shadowRadius = 28;
    _panelView.layer.shadowOffset = CGSizeMake(0, 12);
    _glassBlur = AddGlass(_panelView, _panelView.bounds, 24, 0.38);
    _panelEdge = EdgeHighlight(_panelView.bounds, 24);
    [_panelView.layer addSublayer:_panelEdge];
    [self addSubview:_panelView];

    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    pan.delegate = (id<UIGestureRecognizerDelegate>)self;
    [self addGestureRecognizer:pan];

    static const int kIconFont[5] = {0, 2, 3, 0, 4};
    static const unichar kIconGlyph[5] = {'A', 0xE900, 0xE903, 'E', 0xE902};
    static const float kIconPx[5] = {56, 50, 60, 53, 62};
    for (NSInteger i = 0; i < 5; i++) {
        UIButton *tab = [UIButton buttonWithType:UIButtonTypeCustom];
        tab.frame = CGRectMake(12, 14 + i * 64, 62, 58);
        tab.layer.cornerRadius = 18;
        tab.tag = i;
        NSData *fd = [[NSData alloc] initWithBase64EncodedString:GSMIconFontBase64(kIconFont[i]) options:0];
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)fd);
        CGFontRef cgFont = CGFontCreateWithDataProvider(provider);
        CTFontRef ctFont = CTFontCreateWithGraphicsFont(cgFont, kIconPx[i] * 0.82, NULL, NULL);
        tab.titleLabel.font = (__bridge UIFont *)ctFont;
        [tab setTitle:[NSString stringWithCharacters:&kIconGlyph[i] length:1]
             forState:UIControlStateNormal];
        [tab addTarget:self action:@selector(selectTab:) forControlEvents:UIControlEventTouchUpInside];
        [self.railView addSubview:tab];
        [self.tabButtons addObject:tab];
        CFRelease(ctFont); CFRelease(cgFont); CFRelease(provider);
    }
    _contentView = [[UIScrollView alloc]
        initWithFrame:CGRectMake(114, 0, frame.size.width - 114, frame.size.height)];
    _contentView.showsVerticalScrollIndicator = YES;
    [self addSubview:_contentView];

    UIView *grip = [[UIView alloc]
        initWithFrame:CGRectMake(frame.size.width - 18, frame.size.height - 18, 18, 18)];
    grip.backgroundColor = GlassFill(0.22);
    grip.layer.cornerRadius = 9;
    grip.layer.borderWidth = 1;
    grip.layer.borderColor = GlassStroke(0.35).CGColor;
    grip.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    [grip addGestureRecognizer:[[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleResize:)]];
    [self addSubview:grip];

    [self rebuildContent];
    return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    CGPoint loc = [touch locationInView:self];
    return loc.x < 100; // drag from rail only
}
- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint d = [pan translationInView:self.superview];
    self.center = CGPointMake(self.center.x + d.x, self.center.y + d.y);
    [pan setTranslation:CGPointZero inView:self.superview];
}
- (void)handleResize:(UIPanGestureRecognizer *)pan {
    CGPoint d = [pan translationInView:self.superview];
    self.uiScale = MAX(0.45, MIN(1.15, self.uiScale + d.x / 683.0));
    [pan setTranslation:CGPointZero inView:self.superview];
    [self applyLogicalSizeAnimated:NO];
}
- (void)selectTab:(UIButton *)sender {
    if (sender.tag == self.selectedTab) return;
    CGFloat dir = sender.tag > self.selectedTab ? 1 : -1;
    self.selectedTab = sender.tag;
    [self saveState];
    if (self.onTabChange) self.onTabChange(self.selectedTab);
    [self applyLogicalSizeAnimated:YES];
    [self closePopup];
    self.contentView.contentOffset = CGPointZero;
    [UIView animateWithDuration:0.11 delay:0
                        options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.contentView.alpha = 0;
        self.contentView.transform = CGAffineTransformMakeTranslation(0, dir * 14);
    } completion:^(BOOL done) {
        [self rebuildContent];
        self.contentView.transform = CGAffineTransformMakeTranslation(0, dir * 14);
        [UIView animateWithDuration:0.11 delay:0
                            options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.contentView.alpha = 1;
            self.contentView.transform = CGAffineTransformIdentity;
        } completion:nil];
    }];
}

// ---------- helpers ----------
- (UILabel *)label:(NSString *)text frame:(CGRect)f parent:(UIView *)parent {
    UILabel *l = [[UILabel alloc] initWithFrame:f];
    l.text = text;
    l.textColor = C(205, 205, 205);
    l.font = [UIFont fontWithName:@"Verdana" size:11];
    [parent addSubview:l];
    return l;
}
- (UIImage *)weaponIcon:(NSInteger)weapon height:(CGFloat)h width:(CGFloat *)outW {
    int si = kWeaponSprite[weapon];
    int off = 0;
    for (int i = 0; i < si; i++) off += GSMWeaponIconWidths[i];
    int ww = GSMWeaponIconWidths[si];
    CGFloat scale = self.weaponStrip.size.height / 48.0;
    CGImageRef slice = CGImageCreateWithImageInRect(self.weaponStrip.CGImage,
        CGRectMake(off * scale, 0, ww * scale, self.weaponStrip.size.height));
    UIImage *img = [UIImage imageWithCGImage:slice];
    CGImageRelease(slice);
    if (outW) *outW = ww * (h / 48.0);
    return img;
}
- (CGRect)sectionRect:(NSDictionary *)sec menuWidth:(CGFloat)mw {
    CGFloat gx = [sec[@"gx"] floatValue], gy = [sec[@"gy"] floatValue];
    CGFloat gw = [sec[@"gw"] floatValue], gh = [sec[@"gh"] floatValue];
    CGFloat a5 = [sec[@"a5"] floatValue], a6 = [sec[@"a6"] floatValue];
    CGFloat W = mw - 128;
    CGFloat cellMin = (W - 2) * 0.2188679277896881;
    CGFloat step = (W - cellMin - 2) / 9;
    CGFloat x = 102 + gx * step - 87;
    CGFloat y = 30 + gy * 43.8196 + a5 - 29;
    CGFloat w = cellMin + gw * step;
    CGFloat h = gh == 0 ? 46 : 67.804 + gh * 43.8196 - a5 - a6;
    if (h < 33.902) h = 33.902;
    return CGRectMake(x, y, w, h);
}
- (NSString *)stateKey:(NSString *)key section:(NSString *)secName {
    if (!key) return @"";
    if (self.selectedTab == 0 && [secName isEqualToString:@"Aimbot"])
        return [NSString stringWithFormat:@"%@@%@", key, self.weaponSel[0]];
    return key;
}

// ---------- popup ----------
- (void)closePopup {
    [self.popup removeFromSuperview];
    self.popup = nil;
}
- (UIView *)showPopupAt:(CGPoint)point size:(CGSize)size {
    [self closePopup];
    CGFloat x = MAX(2, MIN(point.x, self.bounds.size.width - size.width - 2));
    CGFloat y = point.y;
    if (y + size.height > self.bounds.size.height - 2) y = MAX(2, point.y - size.height - 24);
    UIView *pop = [[UIView alloc] initWithFrame:CGRectMake(x, y, size.width, size.height)];
    pop.layer.cornerRadius = 18;
    pop.layer.shadowColor = UIColor.blackColor.CGColor;
    pop.layer.shadowOpacity = 0.4;
    pop.layer.shadowRadius = 20;
    pop.layer.shadowOffset = CGSizeMake(0, 8);
    AddGlass(pop, pop.bounds, 18, 0.42);
    [pop.layer addSublayer:EdgeHighlight(pop.bounds, 18)];
    [self addSubview:pop];
    self.popup = pop;
    LGSpring(pop, 0.42, 0.52, CGAffineTransformMakeScale(0.78, 0.78), 0);
    return pop;
}
- (CGPoint)popupPointFor:(UIView *)sender {
    CGRect r = [sender convertRect:sender.bounds toView:self];
    return CGPointMake(r.origin.x, CGRectGetMaxY(r) + 2);
}
// rows: array of @{title, id, on}
- (void)showListPopupFor:(UIView *)sender rows:(NSArray *)rows width:(CGFloat)w {
    CGFloat rowH = 22;
    UIView *pop = [self showPopupAt:[self popupPointFor:sender]
                               size:CGSizeMake(w, rows.count * rowH + 4)];
    for (NSInteger i = 0; i < (NSInteger)rows.count; i++) {
        NSDictionary *row = rows[i];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(2, 2 + i * rowH, w - 4, rowH);
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.titleEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 0);
        b.titleLabel.font = [UIFont fontWithName:@"Verdana" size:11];
        [b setTitle:row[@"title"] forState:UIControlStateNormal];
        [b setTitleColor:[row[@"on"] boolValue] ? UIColor.whiteColor : C(170, 170, 170)
                forState:UIControlStateNormal];
        b.layer.cornerRadius = 10;
        if ([row[@"on"] boolValue]) b.backgroundColor = GlassFill(0.16);
        b.accessibilityIdentifier = row[@"id"];
        [b addTarget:self action:@selector(popupRowTapped:)
            forControlEvents:UIControlEventTouchUpInside];
        [pop addSubview:b];
    }
}
- (void)popupRowTapped:(UIButton *)sender {
    NSArray *parts = [sender.accessibilityIdentifier componentsSeparatedByString:@"\x01"];
    NSString *action = parts[0];
    if ([action isEqualToString:@"combo"] && parts.count >= 3) {
        self.combos[parts[1]] = parts[2];
    } else if ([action isEqualToString:@"kb"] && parts.count >= 3) {
        self.kbs[parts[1]] = parts[2];
    } else if ([action isEqualToString:@"weapon"] && parts.count >= 2) {
        [self selectRageWeapon:[parts[1] integerValue]];
        return; // selectRageWeapon closes popup + rebuilds
    }
    [self saveState];
    [self closePopup];
    [self rebuildContent];
    if (self.onWatermarkChange) self.onWatermarkChange();
}

// ---------- weapon switching ----------
- (void)selectRageWeapon:(NSInteger)idx {
    CGFloat dir = idx > self.weaponSel[0].integerValue ? 1 : -1;
    self.weaponSel[0] = @(idx);
    [self closePopup];
    [self rebuildContent];
    for (UIView *sub in self.contentView.subviews) {
        if ([sub.accessibilityIdentifier isEqualToString:@"aimbox"]) {
            sub.transform = CGAffineTransformMakeTranslation(0, dir * 600);
            sub.alpha = 0;
            LGSpring(sub, 0.30, 0.75, sub.transform, 0);
        }
    }
}
- (void)legitWeaponTapped:(UIButton *)sender {
    CGFloat dir = sender.tag > self.weaponSel[1].integerValue ? 1 : -1;
    if (sender.tag == self.weaponSel[1].integerValue) return;
    self.weaponSel[1] = @(sender.tag);
    [self closePopup];
    [self rebuildContent];
    for (UIView *sub in self.contentView.subviews) {
        if ([sub.accessibilityIdentifier isEqualToString:@"slidebox"]) {
            sub.transform = CGAffineTransformMakeTranslation(dir * 600, 0);
            sub.alpha = 0;
            LGSpring(sub, 0.30, 0.75, sub.transform, 0);
        }
    }
}
- (void)weaponEnableTapped:(UIButton *)sender {
    NSString *k = [NSString stringWithFormat:@"0-%ld", (long)sender.tag];
    self.weaponEnabled[k] = @(![self.weaponEnabled[k] boolValue]);
    BOOL on = [self.weaponEnabled[k] boolValue];
    [self styleSwitch:sender on:on];
}
- (void)rageSelectorTapped:(UIButton *)sender {
    CGFloat rowH = 26;
    UIView *pop = [self showPopupAt:[self popupPointFor:sender]
                               size:CGSizeMake(230, 8 * rowH + 4)];
    for (NSInteger i = 0; i < 8; i++) {
        UIView *row = [[UIView alloc] initWithFrame:CGRectMake(2, 2 + i * rowH, 226, rowH)];
        row.layer.cornerRadius = 10;
        if (i == self.weaponSel[0].integerValue) row.backgroundColor = GlassFill(0.16);
        [pop addSubview:row];
        UIButton *cb = [UIButton buttonWithType:UIButtonTypeCustom];
        cb.frame = CGRectMake(4, 4, 30, 18);
        cb.tag = i;
        BOOL on = [self.weaponEnabled[[NSString stringWithFormat:@"0-%ld", (long)i]] boolValue];
        [self styleSwitch:cb on:on];
        [cb addTarget:self action:@selector(weaponEnableTapped:)
            forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:cb];
        CGFloat iw;
        UIImage *icon = [self weaponIcon:i height:16 width:&iw];
        UIImageView *iv = [[UIImageView alloc] initWithImage:icon];
        iv.frame = CGRectMake(42, 5, iw, 16);
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.alpha = i == self.weaponSel[0].integerValue ? 1 : 0.55;
        [row addSubview:iv];
        UIButton *pick = [UIButton buttonWithType:UIButtonTypeCustom];
        pick.frame = CGRectMake(42, 0, 184, rowH);
        pick.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        pick.titleEdgeInsets = UIEdgeInsetsMake(0, iw + 10, 0, 0);
        pick.titleLabel.font = [UIFont fontWithName:@"Verdana" size:11];
        [pick setTitle:WeaponNames()[i] forState:UIControlStateNormal];
        [pick setTitleColor:i == self.weaponSel[0].integerValue ? UIColor.whiteColor : C(150, 150, 150)
                   forState:UIControlStateNormal];
        pick.accessibilityIdentifier =
            [NSString stringWithFormat:@"weapon\x01%ld", (long)i];
        [pick addTarget:self action:@selector(popupRowTapped:)
            forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:pick];
    }
}

- (void)styleSwitch:(UIButton *)b on:(BOOL)on {
    b.backgroundColor = on ? [self accent] : GlassFill(0.18);
    b.layer.cornerRadius = b.bounds.size.height / 2;
    b.layer.borderWidth = 1;
    b.layer.borderColor = GlassStroke(0.25).CGColor;
    for (UIView *v in [b.subviews copy]) if (v.tag == 777) [v removeFromSuperview];
    CGFloat d = b.bounds.size.height - 4;
    UIView *knob = [[UIView alloc] initWithFrame:CGRectMake(
        on ? b.bounds.size.width - d - 2 : 2, 2, d, d)];
    knob.tag = 777;
    knob.backgroundColor = UIColor.whiteColor;
    knob.layer.cornerRadius = d / 2;
    knob.layer.shadowColor = UIColor.blackColor.CGColor;
    knob.layer.shadowOpacity = 0.3;
    knob.layer.shadowRadius = 3;
    knob.layer.shadowOffset = CGSizeMake(0, 1);
    knob.userInteractionEnabled = NO;
    [b addSubview:knob];
}
- (void)pressDown:(UIButton *)b {
    [UIView animateWithDuration:0.30 delay:0 usingSpringWithDamping:0.82
          initialSpringVelocity:0 options:UIViewAnimationOptionCurveEaseOut
                     animations:^{ b.transform = CGAffineTransformMakeScale(0.90, 0.90); }
                     completion:nil];
}
- (void)pressUp:(UIButton *)b {
    LGSpring(b, 0.28, 0.58, b.transform, 1);
}
- (void)addPress:(UIButton *)b {
    [b addTarget:self action:@selector(pressDown:) forControlEvents:UIControlEventTouchDown];
    [b addTarget:self action:@selector(pressUp:)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                         UIControlEventTouchCancel];
}

// ---------- control actions ----------
- (void)toggleTapped:(UIButton *)sender {
    NSString *key = sender.accessibilityIdentifier;
    BOOL on = ![self.checks[key] boolValue];
    self.checks[key] = @(on);
    [UIView animateWithDuration:0.27 delay:0
                        options:UIViewAnimationOptionCurveEaseOut animations:^{
        [self styleSwitch:sender on:on];
    } completion:^(BOOL done) {
        [self saveState];
        [self rebuildContent];
        if (self.onWatermarkChange) self.onWatermarkChange();
    }];
}
- (void)sliderDown:(UISlider *)sender {
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.58
          initialSpringVelocity:0 options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         sender.transform = CGAffineTransformMakeScale(1, 1.5);
                     } completion:nil];
}
- (void)sliderUp:(UISlider *)sender {
    LGSpring(sender, 0.24, 0.58, sender.transform, 1);
    [self saveState];
}
- (void)sliderChanged:(UISlider *)sender {
    self.sliders[sender.accessibilityIdentifier] = @(sender.value);
    for (UIView *sub in sender.superview.subviews) {
        if ([sub.accessibilityIdentifier isEqualToString:
                [sender.accessibilityIdentifier stringByAppendingString:@"_label"]]) {
            NSString *base = [((UILabel *)sub).text componentsSeparatedByString:@" "]
                .firstObject;
            // label format "<name...> <value>": rebuild from stored base in title
            NSString *full = ((UILabel *)sub).text;
            NSRange sp = [full rangeOfString:@" " options:NSBackwardsSearch];
            if (sp.location != NSNotFound) base = [full substringToIndex:sp.location];
            BOOL small = sender.maximumValue - sender.minimumValue <= 2;
            ((UILabel *)sub).text = [NSString stringWithFormat:@"%@ %@",
                base, small ? [NSString stringWithFormat:@"%.2f", sender.value]
                            : [NSString stringWithFormat:@"%.0f", sender.value]];
        }
    }
}
- (void)comboTapped:(UIButton *)sender {
    NSString *key = sender.accessibilityIdentifier;
    // find options
    NSArray *opts = @[];
    for (NSDictionary *sec in GSMMenuData()[self.selectedTab][@"sections"])
        for (NSDictionary *it in sec[@"items"])
            if ([[self stateKey:it[@"key"] section:sec[@"name"]] isEqualToString:key])
                opts = it[@"options"];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *o in opts)
        [rows addObject:@{@"title": o,
                          @"id": [NSString stringWithFormat:@"combo\x01%@\x01%@", key, o],
                          @"on": @([self.combos[key] isEqualToString:o])}];
    [self showListPopupFor:sender rows:rows width:MAX(140, sender.bounds.size.width)];
}
- (void)keybindTapped:(UIButton *)sender {
    NSString *key = sender.accessibilityIdentifier;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *s in @[@"always", @"on hotkey", @"toggle", @"off hotkey"])
        [rows addObject:@{@"title": s,
                          @"id": [NSString stringWithFormat:@"kb\x01%@\x01%@", key, s],
                          @"on": @([(self.kbs[key] ?: @"always") isEqualToString:s])}];
    [self showListPopupFor:sender rows:rows width:110];
}
- (void)colorTapped:(UIButton *)sender {
    NSString *key = sender.accessibilityIdentifier;
    CGPoint p = [self popupPointFor:sender];
    UIView *pop = [self showPopupAt:p size:CGSizeMake(180, 175)];
    GSMColorPicker *picker = [[GSMColorPicker alloc] initWithFrame:pop.bounds
                                                             color:[self colorForKey:key]];
    __weak GSMMenuView *weakSelf = self;
    __weak UIButton *weakSender = sender;
    picker.onChange = ^(UIColor *c) {
        weakSelf.colors[key] = ColorHex(c);
        weakSender.backgroundColor = c;
        [weakSelf saveState];
    };
    [pop addSubview:picker];
}
// rebuild but keep the color popup on top (MenuColor live accent update)
- (void)rebuildContentKeepingPopup {
    UIView *pop = self.popup;
    [self rebuildContent];
    if (pop) {
        [self addSubview:pop];
        self.popup = pop;
    }
}
- (void)categoryTapped:(UIButton *)sender {
    self.vcat = sender.tag;
    [self saveState];
    [self applyLogicalSizeAnimated:YES];
    [self closePopup];
    [self rebuildContent];
}

// ---------- rebuild ----------
- (void)rebuildContent {
    for (NSInteger i = 0; i < (NSInteger)self.tabButtons.count; i++) {
        [self.tabButtons[i] setTitleColor:i == self.selectedTab ? UIColor.whiteColor : C(150, 150, 150)
                                 forState:UIControlStateNormal];
        self.tabButtons[i].backgroundColor =
            i == self.selectedTab ? GlassFill(0.18) : UIColor.clearColor;
        self.tabButtons[i].layer.borderWidth = i == self.selectedTab ? 1 : 0;
        self.tabButtons[i].layer.borderColor = GlassStroke(0.22).CGColor;
    }
    for (UIView *sub in [self.contentView.subviews copy]) [sub removeFromSuperview];

    NSDictionary *tab = GSMMenuData()[self.selectedTab];
    CGFloat menuW = 660; // fixed logical baseline, sections never squeeze
    CGFloat maxBottom = 0;

    for (NSDictionary *sec in tab[@"sections"]) {
        NSInteger cat = [sec[@"cat"] integerValue];
        if (cat >= 0 && cat != self.vcat) continue;
        NSInteger sel = [sec[@"sel"] integerValue];
        CGRect sr = [self sectionRect:sec menuWidth:menuW];
        sr.origin.y += 8;
        UIView *box = [[UIView alloc] initWithFrame:sr];
        StyleGlassCard(box, 16, 0.07);
        box.accessibilityIdentifier = sel ? @"selbox"
            : ([sec[@"name"] isEqualToString:@"Aimbot"] ? @"aimbox" : @"slidebox");
        [self.contentView addSubview:box];

        NSString *title = sec[@"name"];
        if (self.selectedTab == 0 && [title isEqualToString:@"Aimbot"])
            title = [NSString stringWithFormat:@"Aimbot - %@", WeaponNames()[self.weaponSel[0].integerValue]];
        UILabel *tl = [self label:title frame:CGRectMake(12, -7, sr.size.width - 24, 14) parent:box];
        tl.font = [UIFont fontWithName:@"Verdana-Bold" size:11];
        tl.backgroundColor = UIColor.clearColor;
        tl.textColor = [UIColor colorWithWhite:1 alpha:0.88];
        [tl sizeToFit];
        tl.frame = CGRectMake(12, -7, tl.frame.size.width + 6, 14);

        CGFloat x = 20, w = sr.size.width - 40, y = 16;
        CGFloat prevY = y;

        if (sel == 1 && self.selectedTab == 0) {
            // rage weapon selector box
            NSInteger cur = self.weaponSel[0].integerValue;
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.frame = CGRectMake(x, y, MIN(w, 220), 26);
            StyleGlassCard(btn, 13, 0.10);
            btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
            CGFloat iw;
            UIImage *icon = [self weaponIcon:cur height:16 width:&iw];
            [btn setImage:icon forState:UIControlStateNormal];
            btn.imageView.contentMode = UIViewContentModeScaleAspectFit;
            btn.imageEdgeInsets = UIEdgeInsetsMake(3, 8, 3, 0);
            btn.titleEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 0);
            btn.titleLabel.font = [UIFont fontWithName:@"Verdana" size:11];
            [btn setTitle:WeaponNames()[cur] forState:UIControlStateNormal];
            [btn setTitleColor:C(205, 205, 205) forState:UIControlStateNormal];
            [btn addTarget:self action:@selector(rageSelectorTapped:)
                forControlEvents:UIControlEventTouchUpInside];
            [box addSubview:btn];
            y += 28;
        } else if (sel == 2) {
            NSArray *cats = @[@"Enemy", @"World", @"View"];
            CGFloat cx = x;
            for (NSInteger i = 0; i < 3; i++) {
                UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
                b.frame = CGRectMake(cx, y, 90, 22);
                b.tag = i;
                b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
                b.titleLabel.font = [UIFont fontWithName:@"Verdana" size:12];
                [b setTitle:cats[i] forState:UIControlStateNormal];
                [b setTitleColor:i == self.vcat ? UIColor.whiteColor : C(150, 150, 150)
                        forState:UIControlStateNormal];
                b.layer.cornerRadius = 11;
                b.backgroundColor = i == self.vcat ? GlassFill(0.18) : UIColor.clearColor;
                [b addTarget:self action:@selector(categoryTapped:)
                    forControlEvents:UIControlEventTouchUpInside];
                [box addSubview:b];
                cx += 100;
            }
            y += 28;
        }

        for (NSDictionary *it in (sel ? @[] : sec[@"items"])) {
            NSString *type = it[@"t"];
            NSString *rawKey = [it[@"key"] isKindOfClass:[NSString class]] ? it[@"key"] : nil;
            NSString *key = [self stateKey:rawKey section:sec[@"name"]];
            NSString *label = [it[@"label"] isKindOfClass:[NSString class]] ? it[@"label"] : @"";
            if ([label hasPrefix:@"##"]) label = @"";
            NSString *parent = it[@"parent"];
            if (parent.length) {
                NSString *pk = [self stateKey:parent section:sec[@"name"]];
                if (![self.checks[pk] boolValue] && !self.combos[pk]) continue;
            }
            NSDictionary *cond = [it[@"cond"] isKindOfClass:[NSDictionary class]] ? it[@"cond"] : nil;
            if (cond) {
                NSString *cur = self.combos[cond[@"k"]] ?: cond[@"def"];
                if (![cur isEqualToString:cond[@"v"]]) continue;
            }
            CGFloat indent = [it[@"indent"] floatValue] * 10;

            if ([type isEqualToString:@"Checkbox"]) {
                prevY = y;
                BOOL on = [self.checks[key] boolValue];
                UIButton *cb = [UIButton buttonWithType:UIButtonTypeCustom];
                cb.frame = CGRectMake(x + indent, y, 34, 20);
                [self styleSwitch:cb on:on];
                cb.accessibilityIdentifier = key;
                [cb addTarget:self action:@selector(toggleTapped:)
                    forControlEvents:UIControlEventTouchUpInside];
                [self addPress:cb];
                [box addSubview:cb];
                UILabel *l = [self label:label frame:CGRectMake(x + indent + 42, y + 2, w - indent - 86, 16)
                                  parent:box];
                if ([it[@"res"] intValue] & 4) l.textColor = C(182, 182, 101);
                else if (!on) l.textColor = C(175, 175, 175);
                y += 24;
            } else if ([type isEqualToString:@"Keybind"]) {
                UIButton *kb = [UIButton buttonWithType:UIButtonTypeCustom];
                NSString *mode = self.kbs[key] ?: @"always";
                NSString *text = [NSString stringWithFormat:@"[%@]", mode];
                kb.titleLabel.font = [UIFont fontWithName:@"Verdana" size:9];
                CGFloat tw = [text sizeWithAttributes:@{NSFontAttributeName: kb.titleLabel.font}].width + 6;
                kb.frame = CGRectMake(sr.size.width - 16 - tw, prevY, tw, 16);
                [kb setTitle:text forState:UIControlStateNormal];
                [kb setTitleColor:C(150, 150, 150) forState:UIControlStateNormal];
                kb.accessibilityIdentifier = key;
                [kb addTarget:self action:@selector(keybindTapped:)
                    forControlEvents:UIControlEventTouchUpInside];
                [box addSubview:kb];
            } else if ([type isEqualToString:@"Color"]) {
                BOOL attached = label.length == 0 || [label isEqualToString:rawKey];
                CGFloat sy = attached ? prevY + 3 : y + 3;
                if (!attached) {
                    [self label:label frame:CGRectMake(x, y, w - 60, 16) parent:box];
                    prevY = y;
                    y += 19;
                }
                UIButton *sw = [UIButton buttonWithType:UIButtonTypeCustom];
                CGFloat cxoff = [it[@"cx"] floatValue];
                sw.frame = CGRectMake(sr.size.width - 35 + cxoff, sy, 17, 9);
                sw.backgroundColor = [self colorForKey:rawKey];
                sw.layer.cornerRadius = 4.5;
                sw.layer.borderWidth = 1;
                sw.layer.borderColor = GlassStroke(0.4).CGColor;
                sw.accessibilityIdentifier = rawKey;
                [sw addTarget:self action:@selector(colorTapped:)
                    forControlEvents:UIControlEventTouchUpInside];
                [box addSubview:sw];
            } else if ([type isEqualToString:@"Slider"]) {
                prevY = y;
                float mn = [it[@"mn"] floatValue], mx = [it[@"mx"] floatValue];
                float v = self.sliders[key] ? [self.sliders[key] floatValue] : mn;
                NSString *fmt = [it[@"fmt"] isKindOfClass:[NSString class]] ? it[@"fmt"] : nil;
                NSString *val = (mx - mn <= 2)
                    ? [NSString stringWithFormat:@"%.2f", v]
                    : [NSString stringWithFormat:@"%.0f%@", v,
                       [fmt containsString:@"%%"] ? @"%" : @""];
                UILabel *slLabel = [self label:[NSString stringWithFormat:@"%@ %@", label, val]
                      frame:CGRectMake(x, y, w, 16) parent:box];
                slLabel.accessibilityIdentifier = [key stringByAppendingString:@"_label"];
                UISlider *sl = [[UISlider alloc]
                    initWithFrame:CGRectMake(x, y + 14, MIN(w, 202), 22)];
                sl.minimumValue = mn;
                sl.maximumValue = mx;
                sl.value = v;
                {
                    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
                    CGContextRef tc = UIGraphicsGetCurrentContext();
                    CGContextSetShadowWithColor(tc, CGSizeMake(0, 1), 3,
                        [UIColor colorWithWhite:0 alpha:0.35].CGColor);
                    [UIColor.whiteColor setFill];
                    CGContextFillEllipseInRect(tc, CGRectMake(1, 1, 20, 20));
                    UIImage *thumb = UIGraphicsGetImageFromCurrentImageContext();
                    UIGraphicsEndImageContext();
                    [sl setThumbImage:thumb forState:UIControlStateNormal];
                    [sl setThumbImage:thumb forState:UIControlStateHighlighted];
                    UIGraphicsBeginImageContextWithOptions(CGSizeMake(8, 8), NO, 0);
                    [[self accent] setFill];
                    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 8, 8)
                                                cornerRadius:4] fill];
                    UIImage *minTrack = [UIGraphicsGetImageFromCurrentImageContext()
                        resizableImageWithCapInsets:UIEdgeInsetsMake(0, 4, 0, 4)];
                    UIGraphicsEndImageContext();
                    UIGraphicsBeginImageContextWithOptions(CGSizeMake(8, 8), NO, 0);
                    [GlassFill(0.22) setFill];
                    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 8, 8)
                                                cornerRadius:4] fill];
                    UIImage *maxTrack = [UIGraphicsGetImageFromCurrentImageContext()
                        resizableImageWithCapInsets:UIEdgeInsetsMake(0, 4, 0, 4)];
                    UIGraphicsEndImageContext();
                    [sl setMinimumTrackImage:minTrack forState:UIControlStateNormal];
                    [sl setMaximumTrackImage:maxTrack forState:UIControlStateNormal];
                }
                sl.accessibilityIdentifier = key;
                [sl addTarget:self action:@selector(sliderChanged:)
                    forControlEvents:UIControlEventValueChanged];
                [sl addTarget:self action:@selector(sliderDown:)
                    forControlEvents:UIControlEventTouchDown];
                [sl addTarget:self action:@selector(sliderUp:)
                    forControlEvents:UIControlEventTouchUpInside |
                                     UIControlEventTouchUpOutside |
                                     UIControlEventTouchCancel];
                [box addSubview:sl];
                y += 36;
            } else if ([type isEqualToString:@"Combo"] || [type isEqualToString:@"MultiCombo"]) {
                prevY = y;
                if (label.length) {
                    [self label:label frame:CGRectMake(x, y, w, 16) parent:box];
                    y += 17;
                }
                NSArray *opts = it[@"options"];
                NSString *cur = self.combos[key] ?: (opts.count ? opts[0] : @"-");
                UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
                btn.frame = CGRectMake(x, y, MIN(w, 202), 24);
                StyleGlassCard(btn, 12, 0.10);
                btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
                btn.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 0);
                btn.titleLabel.font = [UIFont fontWithName:@"Verdana" size:11];
                [btn setTitle:cur forState:UIControlStateNormal];
                [btn setTitleColor:C(187, 187, 187) forState:UIControlStateNormal];
                btn.accessibilityIdentifier = key;
                [btn addTarget:self action:@selector(comboTapped:)
                    forControlEvents:UIControlEventTouchUpInside];
                [box addSubview:btn];
                y += 26;
            } else if ([type isEqualToString:@"Button"]) {
                prevY = y;
                UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
                btn.frame = CGRectMake(x, y, w, 28);
                StyleGlassCard(btn, 14, 0.12);
                btn.titleLabel.font = [UIFont fontWithName:@"Verdana" size:11];
                [btn setTitle:label forState:UIControlStateNormal];
                [btn setTitleColor:C(205, 205, 205) forState:UIControlStateNormal];
                [box addSubview:btn];
                y += 33;
            } else if ([type isEqualToString:@"Group"]) {
                prevY = y;
                UILabel *l = [self label:label frame:CGRectMake(x, y, w, 16) parent:box];
                l.textColor = C(150, 150, 150);
                y += 19;
            } else if ([type isEqualToString:@"Field"]) {
                prevY = y;
                UITextField *tf = [[UITextField alloc]
                    initWithFrame:CGRectMake(x, y, MIN(w, 202), 20)];
                StyleGlassCard(tf, 10, 0.10);
                tf.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 1)];
                tf.leftViewMode = UITextFieldViewModeAlways;
                tf.textColor = C(205, 205, 205);
                tf.font = [UIFont fontWithName:@"Verdana" size:11];
                [box addSubview:tf];
                y += 26;
            } else if ([type isEqualToString:@"ConfigList"]) {
                prevY = y;
                UIView *list = [[UIView alloc] initWithFrame:CGRectMake(x, y, MIN(w, 202), 110)];
                StyleGlassCard(list, 12, 0.08);
                [box addSubview:list];
                [self label:@"default" frame:CGRectMake(6, 4, 120, 16) parent:list];
                y += 118;
            }
        }
        CGFloat panelH = MAX(sr.size.height, y + 8);
        box.frame = CGRectMake(sr.origin.x, sr.origin.y, sr.size.width, panelH);
        maxBottom = MAX(maxBottom, sr.origin.y + panelH);
    }
    self.contentView.contentSize =
        CGSizeMake(self.contentView.bounds.size.width, maxBottom + 12);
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

@interface GSMToggleDrag : NSObject
@property (nonatomic, assign) BOOL dragged;
- (void)handlePan:(UIPanGestureRecognizer *)pan;
@end
@implementation GSMToggleDrag
- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *v = pan.view;
    CGPoint d = [pan translationInView:v.superview];
    if (fabs(d.x) + fabs(d.y) > 5) self.dragged = YES;
    v.center = CGPointMake(v.center.x + d.x, v.center.y + d.y);
    [pan setTranslation:CGPointZero inView:v.superview];
}
@end
static GSMToggleDrag *gToggleDrag;

// ---------- watermark ----------
@interface GSMWatermark : UIView
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) CAGradientLayer *grad;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, assign) NSTimeInterval start;
- (void)updateText;
- (void)placeIn:(UIView *)parent position:(NSString *)pos;
@end
@implementation GSMWatermark
- (instancetype)init {
    self = [super initWithFrame:CGRectMake(0, 0, 430, 20)];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.hidden = YES;
    _start = [NSDate date].timeIntervalSince1970;
    _grad = [CAGradientLayer layer];
    _grad.colors = @[(id)[UIColor colorWithWhite:0 alpha:0].CGColor,
                     (id)[UIColor colorWithRed:0.03 green:0.03 blue:0.04 alpha:0.62].CGColor,
                     (id)[UIColor colorWithRed:0.03 green:0.03 blue:0.04 alpha:0.62].CGColor,
                     (id)[UIColor colorWithWhite:0 alpha:0].CGColor];
    _grad.locations = @[@0, @0.06, @0.94, @1];
    _grad.startPoint = CGPointMake(0, 0.5);
    _grad.endPoint = CGPointMake(1, 0.5);
    _grad.frame = self.bounds;
    [self.layer addSublayer:_grad];
    _label = [[UILabel alloc] initWithFrame:self.bounds];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.font = [UIFont fontWithName:@"Verdana" size:11];
    [self addSubview:_label];
    return self;
}
- (void)updateText {
    UIColor *green = HexColor(@"#a3d41f");
    UIColor *white = UIColor.whiteColor;
    UIColor *purple = C(128, 0, 255);
    int fps = 59 + (arc4random_uniform(2));
    NSTimeInterval run = [NSDate date].timeIntervalSince1970 - self.start;
    NSString *runStr = [NSString stringWithFormat:@"%02d:%02d",
                        (int)run / 60, (int)run % 60];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss";
    NSString *clock = [df stringFromDate:[NSDate date]];
    NSArray *parts = @[
        @[@"valen", white], @[@"tino", green],
        @[[NSString stringWithFormat:@"  %d", fps], green], @[@" FPS  ", white],
        @[runStr, white], @[@"  ", white],
        @[clock, green], @[@"  loopback:1  ", white],
        @[@"0", purple], @[@" SPEED  ", white],
        @[@"0", green], @[@" K/D", white]];
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    for (NSArray *part in parts)
        [out appendAttributedString:[[NSAttributedString alloc]
            initWithString:part[0]
                attributes:@{NSForegroundColorAttributeName: part[1],
                             NSFontAttributeName: [UIFont fontWithName:@"Verdana" size:11]}]];
    self.label.attributedText = out;
    CGSize sz = [out size];
    CGFloat w = sz.width + 28;
    CGPoint c = self.center;
    self.bounds = CGRectMake(0, 0, w, 20);
    self.center = c;
    self.grad.frame = self.bounds;
    self.label.frame = self.bounds;
}
- (void)placeIn:(UIView *)parent position:(NSString *)pos {
    [self updateText];
    CGFloat W = parent.bounds.size.width, H = parent.bounds.size.height;
    CGFloat w = self.bounds.size.width, h = 20, m = 10;
    CGPoint c;
    if ([pos isEqualToString:@"Bottom right"]) c = CGPointMake(W - m - w / 2, H - m - h / 2);
    else if ([pos isEqualToString:@"Bottom center"]) c = CGPointMake(W / 2, H - m - h / 2);
    else if ([pos isEqualToString:@"Top left"]) c = CGPointMake(m + w / 2 + 64, m + h / 2);
    else if ([pos isEqualToString:@"Bottom left"]) c = CGPointMake(m + w / 2, H - m - h / 2);
    else c = CGPointMake(W - m - w / 2, m + h / 2); // Top right
    [UIView animateWithDuration:0.55 delay:0 usingSpringWithDamping:0.75
        initialSpringVelocity:0 options:UIViewAnimationOptionCurveEaseOut
        animations:^{ self.center = c; } completion:nil];
}
@end

static UIFont *TabGlyphFont(NSInteger tab, CGFloat px) {
    static const int kFont[5] = {0, 2, 3, 0, 4};
    static const float kPx[5] = {56, 50, 60, 53, 62};
    NSData *fd = [[NSData alloc] initWithBase64EncodedString:GSMIconFontBase64(kFont[tab]) options:0];
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)fd);
    CGFontRef cgFont = CGFontCreateWithDataProvider(provider);
    CTFontRef ctFont = CTFontCreateWithGraphicsFont(cgFont, px * kPx[tab] / 56.0, NULL, NULL);
    UIFont *f = (__bridge UIFont *)ctFont;
    CFRelease(ctFont); CFRelease(cgFont); CFRelease(provider);
    return f;
}
static NSString *TabGlyph(NSInteger tab) {
    static const unichar kGlyph[5] = {'A', 0xE900, 0xE903, 'E', 0xE902};
    unichar g = kGlyph[tab];
    return [NSString stringWithCharacters:&g length:1];
}

__attribute__((constructor))
static void GSMMenuInit(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIWindow *window = GSMKeyWindow();
        if (!window) return;
        CGRect bounds = window.bounds;
        GSMMenuView *menu = [[GSMMenuView alloc]
            initWithFrame:CGRectMake(0, 0, 683, 473)];
        CGFloat scale = MIN(560, bounds.size.width * 0.72) / 683.0;
        if (531 * scale > bounds.size.height - 40)
            scale = (bounds.size.height - 40) / 531.0;
        menu.uiScale = scale;
        menu.center = CGPointMake(bounds.size.width / 2, bounds.size.height / 2);
        [menu applyLogicalSizeAnimated:NO];
        menu.alpha = 0;
        [window addSubview:menu];
        LGSpring(menu, 0.34, 0.72, CGAffineTransformMakeScale(scale * 0.78, scale * 0.78), 0);
        menu.transform = CGAffineTransformMakeScale(scale, scale);

        GSMWatermark *wm = [[GSMWatermark alloc] init];
        [window addSubview:wm];
        __weak GSMMenuView *weakMenu = menu;
        __weak GSMWatermark *weakWm = wm;
        __weak UIWindow *weakWindow = window;
        void (^refreshWm)(void) = ^{
            BOOL on = [weakMenu.checks[@"misc_watermark"] boolValue];
            if (on) {
                weakWm.hidden = NO;
                [weakWindow bringSubviewToFront:weakWm];
                NSString *pos = weakMenu.combos[@"misc_watermark_pos"] ?: @"Top right";
                [weakWm placeIn:weakWindow position:pos];
                if (!weakWm.timer)
                    weakWm.timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES
                        block:^(NSTimer *t) { [weakWm updateText]; }];
            } else {
                weakWm.hidden = YES;
                [weakWm.timer invalidate];
                weakWm.timer = nil;
            }
        };
        menu.onWatermarkChange = refreshWm;
        refreshWm();

        UIButton *toggle = [UIButton buttonWithType:UIButtonTypeCustom];
        toggle.frame = CGRectMake(16, 60, 52, 52);
        toggle.layer.cornerRadius = 26;
        toggle.layer.shadowColor = UIColor.blackColor.CGColor;
        toggle.layer.shadowOpacity = 0.4;
        toggle.layer.shadowRadius = 14;
        toggle.layer.shadowOffset = CGSizeMake(0, 6);
        AddGlass(toggle, toggle.bounds, 26, 0.30);
        [toggle.layer addSublayer:EdgeHighlight(toggle.bounds, 26)];
        [toggle setTitle:TabGlyph(menu.selectedTab) forState:UIControlStateNormal];
        [toggle setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        toggle.titleLabel.font = TabGlyphFont(menu.selectedTab, 34);
        __weak UIButton *weakToggle = toggle;
        menu.onTabChange = ^(NSInteger tab) {
            [weakToggle setTitle:TabGlyph(tab) forState:UIControlStateNormal];
            weakToggle.titleLabel.font = TabGlyphFont(tab, 34);
            LGSpring(weakToggle, 0.28, 0.62, CGAffineTransformMakeScale(0.78, 0.78), 1);
        };
        gToggleDrag = [[GSMToggleDrag alloc] init];
        [toggle addGestureRecognizer:[[UIPanGestureRecognizer alloc]
            initWithTarget:gToggleDrag action:@selector(handlePan:)]];
        [toggle addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            if (gToggleDrag.dragged) { gToggleDrag.dragged = NO; return; }
            weakMenu.hidden = !weakMenu.hidden;
            if (!weakMenu.hidden) {
                [weakMenu.superview bringSubviewToFront:weakMenu];
                [weakMenu.superview bringSubviewToFront:weakToggle];
            }
        }] forControlEvents:UIControlEventTouchUpInside];
        [window addSubview:toggle];
        NSLog(@"[valentino] liquid glass menu UI loaded (UI only, no game features)");
    });
}
