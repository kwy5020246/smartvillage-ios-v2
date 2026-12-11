#import "ViewController.h"
#import <WebKit/WebKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreLocation/CoreLocation.h>

@interface ViewController () <WKScriptMessageHandler, WKNavigationDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, CLLocationManagerDelegate>
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIImagePickerController *imagePicker;
@property (nonatomic, strong) CLLocationManager *locationManager;
@end

@implementation ViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor whiteColor];

    WKUserContentController *uc = [[WKUserContentController alloc] init];
    [uc addScriptMessageHandler:self name:@"iosBridge"];
    WKWebViewConfiguration *cfg = [[WKWebViewConfiguration alloc] init];
    cfg.userContentController = uc;

    self.webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:cfg];
    self.webView.navigationDelegate = self;
    self.webView.backgroundColor = [UIColor whiteColor];
    self.webView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.webView];
    [NSLayoutConstraint activateConstraints:@[
        [self.webView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.webView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.webView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.webView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];

    self.locationManager = [[CLLocationManager alloc] init];
    self.locationManager.delegate = self;
    self.locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters;

    NSURL *url = [[NSBundle mainBundle] URLForResource:@"index" withExtension:@"html"];
    if (url) [self.webView loadFileURL:url allowingReadAccessToURL:[url URLByDeletingLastPathComponent]];
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    NSString *js = @"(function(){"
        "if(window.Android)return;"
        "window.Android={saveFile:function(name,b64,mime){try{window.webkit.messageHandlers.iosBridge.postMessage({type:'saveFile',name:name,data:b64,mime:mime||'text/plain'})}catch(e){}}};"
        "window.NativeCamera={takePhoto:function(){try{window.webkit.messageHandlers.iosBridge.postMessage({type:'cameraTake'})}catch(e){window.onNativePhotoError&&window.onNativePhotoError('相机启动失败')}}};"
        "window.NativeDial={dial:function(n){try{window.webkit.messageHandlers.iosBridge.postMessage({type:'dial',number:n||''})}catch(e){}}};"
        "window.NativeLocation={getLocation:function(){try{window.webkit.messageHandlers.iosBridge.postMessage({type:'locationGet'})}catch(e){window.onNativeLocation&&window.onNativeLocation('{}')}}};"
        "})();";
    [webView evaluateJavaScript:js completionHandler:nil];
}

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.body isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *body = (NSDictionary *)message.body;
    NSString *type = body[@"type"];
    if ([type isEqualToString:@"saveFile"]) {
        NSString *name = body[@"name"] ?: @"导出文件";
        NSString *b64 = body[@"data"] ?: @"";
        NSData *data = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
        if (!data) return;
        NSArray *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        NSString *dir = paths.firstObject;
        NSString *path = [dir stringByAppendingPathComponent:name];
        [data writeToFile:path atomically:YES];
        NSString *alert = [NSString stringWithFormat:@"alert('已保存到“文件”App：%@')", [self jsQuote:name]];
        [self.webView evaluateJavaScript:alert completionHandler:nil];
    } else if ([type isEqualToString:@"cameraTake"]) {
        [self takeNativePhoto];
    } else if ([type isEqualToString:@"locationGet"]) {
        [self startLocation];
    } else if ([type isEqualToString:@"dial"]) {
        NSString *number = body[@"number"] ?: @"";
        NSMutableString *digits = [NSMutableString string];
        for (NSInteger i = 0; i < number.length; i++) {
            unichar ch = [number characterAtIndex:i];
            if ((ch >= '0' && ch <= '9') || ch == '+') [digits appendFormat:@"%C", ch];
        }
        if (digits.length > 0) {
            NSString *tel = [NSString stringWithFormat:@"tel:%@", digits];
            NSURL *url = [NSURL URLWithString:tel];
            if (url && [[UIApplication sharedApplication] canOpenURL:url]) {
                if (@available(iOS 10.0, *)) {
                    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
                } else {
                    [[UIApplication sharedApplication] openURL:url];
                }
            }
        }
    }
}

- (NSString *)jsQuote:(NSString *)text {
    NSString *s = text ?: @"";
    s = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    s = [s stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];
    s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    s = [s stringByReplacingOccurrencesOfString:@"\r" withString:@"\\r"];
    return s;
}

#pragma mark - Native camera (照片记录：现场拍照)

- (void)takeNativePhoto {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) {
        [self jsPhotoError:@"设备不支持相机，可使用“从相册添加照片”"];
        return;
    }
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    if (status == AVAuthorizationStatusDenied || status == AVAuthorizationStatusRestricted) {
        [self jsPhotoError:@"未授权相机权限，请在系统设置中开启"];
        return;
    }
    __weak typeof(self) weakSelf = self;
    void (^presentPicker)(void) = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            UIImagePickerController *picker = [[UIImagePickerController alloc] init];
            picker.sourceType = UIImagePickerControllerSourceTypeCamera;
            picker.delegate = weakSelf;
            picker.allowsEditing = NO;
            weakSelf.imagePicker = picker;
            UIViewController *root = weakSelf.view.window.rootViewController;
            if (root.presentedViewController) root = root.presentedViewController;
            [root presentViewController:picker animated:YES completion:nil];
        });
    };
    if (status == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
            if (granted) presentPicker();
            else dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf jsPhotoError:@"未授权相机权限，可使用“从相册添加照片”"];
            });
        }];
    } else {
        presentPicker();
    }
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
    self.imagePicker = nil;
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    self.imagePicker = nil;
    if (!image) { [self jsPhotoError:@"未获取到照片"]; return; }
    NSData *jpeg = [self jpegDataFromImage:image maxSide:1600 quality:0.78];
    if (!jpeg) { [self jsPhotoError:@"照片处理失败，请重试"]; return; }
    NSString *dataUrl = [NSString stringWithFormat:@"data:image/jpeg;base64,%@", [jpeg base64EncodedStringWithOptions:0]];
    NSString *js = [NSString stringWithFormat:@"window.onNativePhoto && window.onNativePhoto('%@')", [self jsQuote:dataUrl]];
    [self.webView evaluateJavaScript:js completionHandler:nil];
}

- (NSData *)jpegDataFromImage:(UIImage *)image maxSide:(CGFloat)maxSide quality:(CGFloat)quality {
    CGSize size = image.size;
    if (size.width <= 0 || size.height <= 0) return nil;
    CGFloat scale = 1.0;
    if (size.width > maxSide || size.height > maxSide) scale = maxSide / MAX(size.width, size.height);
    CGSize target = CGSizeMake(round(size.width * scale), round(size.height * scale));
    if (@available(iOS 10.0, *)) {
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.opaque = NO;
        fmt.scale = 1.0;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:target format:fmt];
        UIImage *scaled = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull context) {
            [image drawInRect:CGRectMake(0, 0, target.width, target.height)];
        }];
        return UIImageJPEGRepresentation(scaled, quality);
    }
    UIGraphicsBeginImageContextWithOptions(target, NO, 1.0);
    [image drawInRect:CGRectMake(0, 0, target.width, target.height)];
    UIImage *scaled = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return scaled ? UIImageJPEGRepresentation(scaled, quality) : nil;
}

- (void)jsPhotoError:(NSString *)msg {
    NSString *js = [NSString stringWithFormat:@"window.onNativePhotoError && window.onNativePhotoError('%@')", [self jsQuote:msg]];
    [self.webView evaluateJavaScript:js completionHandler:nil];
}

#pragma mark - Native location (照片水印地点)

- (void)startLocation {
    CLAuthorizationStatus status = [CLLocationManager authorizationStatus];
    if (status == kCLAuthorizationStatusNotDetermined) {
        [self.locationManager requestWhenInUseAuthorization];
        return;
    }
    if (status == kCLAuthorizationStatusDenied || status == kCLAuthorizationStatusRestricted) {
        [self jsLocationJson:@"{}"];
        return;
    }
    [self.locationManager startUpdatingLocation];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf.locationManager stopUpdatingLocation];
    });
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    CLLocation *loc = locations.lastObject;
    [manager stopUpdatingLocation];
    if (!loc) { [self jsLocationJson:@"{}"]; return; }
    double lat = loc.coordinate.latitude, lng = loc.coordinate.longitude;
    __weak typeof(self) weakSelf = self;
    CLGeocoder *geocoder = [[CLGeocoder alloc] init];
    [geocoder reverseGeocodeLocation:loc completionHandler:^(NSArray<CLPlacemark *> * _Nullable marks, NSError * _Nullable error) {
        NSString *text = @"";
        CLPlacemark *mark = marks.firstObject;
        if (mark) {
            text = mark.name ?: @"";
            if (text.length == 0) text = mark.locality ?: @"";
            if (text.length == 0) text = mark.administrativeArea ?: @"";
            if (text.length == 0 && mark.addressDictionary) {
                text = [[mark.addressDictionary objectForKey:@"FormattedAddressLines"] firstObject] ?: @"";
            }
        }
        if (text.length == 0) text = [NSString stringWithFormat:@"纬度%.5f，经度%.5f", lat, lng];
        NSString *json = [NSString stringWithFormat:@"{\"text\":\"%@\",\"latitude\":%.5f,\"longitude\":%.5f}",
                          [weakSelf jsonEscape:text], lat, lng];
        [weakSelf jsLocationJson:json];
    }];
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    [manager stopUpdatingLocation];
    [self jsLocationJson:@"{}"];
}

- (void)jsLocationJson:(NSString *)json {
    if (!json || json.length == 0) json = @"{}";
    NSString *js = [NSString stringWithFormat:@"window.onNativeLocation && window.onNativeLocation(%@)", json];
    [self.webView evaluateJavaScript:js completionHandler:nil];
}

- (NSString *)jsonEscape:(NSString *)text {
    NSString *s = text ?: @"";
    s = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    s = [s stringByReplacingOccurrencesOfString:@"\r" withString:@"\\r"];
    s = [s stringByReplacingOccurrencesOfString:@"\t" withString:@"\\t"];
    return s;
}

@end
