#import "LSHistory.h"
#import <MapKit/MapKit.h>
#import <objc/runtime.h>

#pragma mark - 地图选点

@interface LSMapPickerController () <MKMapViewDelegate>
@property (nonatomic, strong) MKMapView *mapView;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIButton *confirmBtn;
@property (nonatomic, assign) CLLocationCoordinate2D picked;
@property (nonatomic, assign) BOOL hasPick;
@end

@implementation LSMapPickerController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"在地图上选位置";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    self.mapView = [[MKMapView alloc] initWithFrame:CGRectZero];
    self.mapView.delegate = self;
    self.mapView.translatesAutoresizingMaskIntoConstraints = NO;
    self.mapView.showsUserLocation = YES;

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
    [self.mapView addGestureRecognizer:tap];

    UILongPressGestureRecognizer *press =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handlePress:)];
    press.minimumPressDuration = 0.4;
    [self.mapView addGestureRecognizer:press];

    [self.view addSubview:self.mapView];

    self.hintLabel = [UILabel new];
    self.hintLabel.text = @"点地图任意位置，或长按放置大头针";
    self.hintLabel.font = [UIFont systemFontOfSize:13];
    self.hintLabel.textColor = [UIColor secondaryLabelColor];
    self.hintLabel.textAlignment = NSTextAlignmentCenter;
    self.hintLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.hintLabel.backgroundColor = [[UIColor systemBackgroundColor] colorWithAlphaComponent:0.92];
    self.hintLabel.layer.cornerRadius = 8;
    self.hintLabel.clipsToBounds = YES;
    [self.view addSubview:self.hintLabel];

    self.confirmBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.confirmBtn setTitle:@"用这个位置" forState:UIControlStateNormal];
    self.confirmBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    self.confirmBtn.backgroundColor = [UIColor systemBlueColor];
    [self.confirmBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.confirmBtn.layer.cornerRadius = 10;
    self.confirmBtn.enabled = NO;
    self.confirmBtn.alpha = 0.45;
    self.confirmBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [self.confirmBtn addTarget:self action:@selector(confirmPick)
              forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.confirmBtn];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.mapView.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [self.mapView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.mapView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.mapView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [self.confirmBtn.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16],
        [self.confirmBtn.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [self.confirmBtn.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
        [self.confirmBtn.heightAnchor constraintEqualToConstant:50],

        [self.hintLabel.bottomAnchor constraintEqualToAnchor:self.confirmBtn.topAnchor constant:-12],
        [self.hintLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [self.hintLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
        [self.hintLabel.heightAnchor constraintEqualToConstant:34],
    ]];

    // 先定位到中国范围，用户自己缩放
    MKCoordinateRegion cn = MKCoordinateRegionMake(CLLocationCoordinate2DMake(34.0, 108.0),
                                                   MKCoordinateSpanMake(30.0, 30.0));
    [self.mapView setRegion:cn animated:NO];
}

- (void)handleTap:(UITapGestureRecognizer *)g {
    CGPoint p = [g locationInView:self.mapView];
    [self dropPinAt:[self.mapView convertPoint:p toCoordinateFromView:self.mapView]];
}

- (void)handlePress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint p = [g locationInView:self.mapView];
    [self dropPinAt:[self.mapView convertPoint:p toCoordinateFromView:self.mapView]];
}

- (void)dropPinAt:(CLLocationCoordinate2D)coord {
    self.picked = coord;
    self.hasPick = YES;

    [self.mapView removeAnnotations:self.mapView.annotations];
    MKPointAnnotation *a = [MKPointAnnotation new];
    a.coordinate = coord;
    [self.mapView addAnnotation:a];

    self.hintLabel.text = [NSString stringWithFormat:@"已选：%.6f, %.6f",
                           coord.latitude, coord.longitude];
    self.hintLabel.textColor = [UIColor labelColor];

    self.confirmBtn.enabled = YES;
    self.confirmBtn.alpha = 1.0;
}

- (void)confirmPick {
    if (!self.hasPick) return;
    CLLocationCoordinate2D c = self.picked;
    void (^cb)(double, double) = self.onPick;
    [self dismissViewControllerAnimated:YES completion:^{
        if (cb) cb(c.latitude, c.longitude);
    }];
}

@end
