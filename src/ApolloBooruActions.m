#import "ApolloBooruActions.h"
#import "ApolloCommon.h"
#import "ApolloToast.h"
#import <Security/Security.h>

static CFStringRef const BooruService = CFSTR("app.apolloreborn.booru-capture");
static CFStringRef const BooruAccount = CFSTR("capture-configuration");
static NSString *const BooruPendingKey = @"WolfBooruPendingCaptures";
static NSMutableDictionary<NSString *, ApolloBooruOperation *> *BooruInFlight;

static NSDictionary *BooruConfiguration(void) {
    CFDictionaryRef query = ApolloCreateGenericPasswordDataQuery(BooruService, BooruAccount);
    CFTypeRef value = NULL;
    OSStatus status = SecItemCopyMatching(query, &value);
    CFRelease(query);
    if (status != errSecSuccess || !value) {
        if (value) CFRelease(value);
        return nil;
    }
    NSData *data = CFBridgingRelease(value);
    if (![data isKindOfClass:NSData.class]) return nil;
    id result = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [result isKindOfClass:NSDictionary.class] ? result : nil;
}

static void BooruConfigure(UIViewController *presenter, void (^ready)(NSDictionary *configuration)) {
    if (!presenter.viewIfLoaded.window) return;
    NSDictionary *existing = BooruConfiguration();
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Add to Booru"
        message:@"Enter the capture origins and capture-only token provided by Wolf Ops. The token stays in this device’s Keychain."
        preferredStyle:UIAlertControllerStyleAlert];
    for (NSString *key in @[@"fast", @"home"]) {
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = [key isEqual:@"fast"] ? @"Tailnet HTTPS origin" : @"Home HTTPS origin";
            field.text = existing[key];
            field.keyboardType = UIKeyboardTypeURL;
            field.autocapitalizationType = UITextAutocapitalizationTypeNone;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
        }];
    }
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = existing ? @"Token (leave blank to keep)" : @"Capture token";
        field.secureTextEntry = YES;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:ready ? @"Save & Add" : @"Save" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSArray<UITextField *> *fields = weakAlert.textFields;
        NSString *fast = [fields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *home = [fields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *token = [fields[2].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSDictionary *previous = BooruConfiguration();
        if (!token.length) token = previous[@"token"];
        if (!ApolloBooruEndpoint(fast) || !ApolloBooruEndpoint(home) || !token.length ||
            [token rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound ||
            [token rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
            ApolloShowToastWithStyle(@"Booru setup incomplete", @"Enter two HTTPS origins and a capture token.", ApolloToastStyleError, nil);
            return;
        }
        NSDictionary *configuration = @{@"fast": fast, @"home": home, @"token": token};
        NSData *data = [NSJSONSerialization dataWithJSONObject:configuration options:0 error:nil];
        if (!data || ApolloUpsertGenericPasswordData(BooruService, BooruAccount, data, kSecAttrAccessibleWhenUnlockedThisDeviceOnly) != errSecSuccess) {
            ApolloShowToastWithStyle(@"Couldn't save Booru settings", @"Keychain write failed. Try again.", ApolloToastStyleError, nil);
            return;
        }
        if (![previous isEqual:configuration]) {
            // Successful replacement closes the old credential's status and
            // fallback paths. Leave retained request IDs available for an
            // explicit recovery of the same selection and destination.
            for (ApolloBooruOperation *operation in BooruInFlight.allValues) [operation cancel];
            [BooruInFlight removeAllObjects];
        }
        if (ready) ready(configuration);
        else ApolloShowToast(@"Booru settings saved");
    }]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

// All receipt state is handled on the main queue. Retain the exact selection
// and request ID before sending, so reselecting after an interruption retries
// the same operation. The configured destination is part of that identity.
static void BooruCapture(NSDictionary *selection, NSDictionary *configuration) {
    NSURL *fast = ApolloBooruEndpoint(configuration[@"fast"]);
    NSURL *home = ApolloBooruEndpoint(configuration[@"home"]);
    NSString *token = configuration[@"token"];
    if (!fast || !home || ![token isKindOfClass:NSString.class] || !token.length) {
        ApolloShowToastWithStyle(@"Booru setup incomplete", @"Open Booru settings to configure capture.", ApolloToastStyleError, nil);
        return;
    }
    NSString *key = ApolloBooruPendingRequestKey(selection, fast, home);
    if (!key) return;
    if (!BooruInFlight) BooruInFlight = [NSMutableDictionary dictionary];
    if (BooruInFlight[key]) {
        ApolloShowToastWithStyle(@"Booru capture pending", @"Waiting for the receipt.", ApolloToastStyleInfo, nil);
        return;
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *pending = [[defaults dictionaryForKey:BooruPendingKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *requestID = pending[key];
    NSMutableDictionary *request = [selection mutableCopy];
    request[@"action"] = requestID ? @"retry" : @"submit";
    request[@"requestId"] = requestID ?: NSUUID.UUID.UUIDString;
    pending[key] = request[@"requestId"];
    [defaults setObject:pending forKey:BooruPendingKey];
    ApolloShowToastWithStyle(@"Adding to Booru…", nil, ApolloToastStyleInfo, nil);

    __block BOOL observedAcceptance = NO;
    BooruInFlight[key] = ApolloBooruSendFollowingStatus(request, fast, home, token, NSURLSessionConfiguration.ephemeralSessionConfiguration, 10, ^(NSDictionary *receipt, NSInteger status, BOOL finished) {
        if (finished) [BooruInFlight removeObjectForKey:key];
        NSString *state = receipt[@"state"];
        if ([state isEqual:@"saved"] && ![receipt[@"source_retryable"] boolValue] && ![receipt[@"source_retrying"] boolValue]) {
            NSMutableDictionary *current = [[defaults dictionaryForKey:BooruPendingKey] mutableCopy];
            [current removeObjectForKey:key];
            [defaults setObject:current forKey:BooruPendingKey];
            ApolloShowToast(@"Saved to Booru");
        } else if (!finished) {
            observedAcceptance = YES;
            NSString *detail = [state isEqual:@"saved"] ? @"Image saved. Resolving its linked original." : @"Checking the capture receipt in the background.";
            ApolloShowToastWithStyle([state isEqual:@"accepted"] ? @"Booru capture accepted" : @"Booru capture pending", detail, ApolloToastStyleInfo, nil);
        } else if ([state isEqual:@"saved"]) {
            ApolloShowToastWithStyle(@"Saved to Booru", @"Linked original needs a retry. Choose the same action again.", ApolloToastStyleInfo, nil);
        } else if (receipt) {
            ApolloShowToastWithStyle([state isEqual:@"failed"] ? @"Booru capture failed" : @"Booru capture incomplete",
                @"Choose the same action again to retry.", ApolloToastStyleError, nil);
        } else if (observedAcceptance) {
            ApolloShowToastWithStyle(@"Booru capture pending", @"Accepted earlier; status unavailable. Choose again to resume.", ApolloToastStyleInfo, nil);
        } else {
            NSString *detail = (status == 401 || status == 403) ? @"Check the token in Booru settings." :
                status == 409 ? @"Booru rejected this selection. The request ID was retained." : @"No confirmed receipt. Choose again to retry safely.";
            ApolloShowToastWithStyle(@"Booru capture failed", detail, ApolloToastStyleError, nil);
        }
    });
}

static UIAction *BooruAction(NSString *title, NSString *symbol, NSDictionary *selection, UIViewController *presenter,
                              void (^afterDismissal)(dispatch_block_t)) {
    __weak UIViewController *weakPresenter = presenter;
    return [UIAction actionWithTitle:title image:[UIImage systemImageNamed:symbol] identifier:nil handler:^(__unused UIAction *action) {
        afterDismissal(^{
            NSDictionary *configuration = BooruConfiguration();
            if (configuration) BooruCapture(selection, configuration);
            else BooruConfigure(weakPresenter, ^(NSDictionary *configured) { BooruCapture(selection, configured); });
        });
    }];
}

UIMenu *ApolloBooruMenu(NSDictionary *image, NSDictionary *post, UIViewController *presenter,
                        void (^afterDismissal)(dispatch_block_t)) {
    if (!post) return nil;
    NSMutableArray *actions = [NSMutableArray array];
    if (image) [actions addObject:BooruAction(@"Add this image", @"photo", image, presenter, afterDismissal)];
    else {
        UIAction *unavailable = [UIAction actionWithTitle:@"Add this image (unavailable)" image:[UIImage systemImageNamed:@"photo"]
            identifier:nil handler:^(__unused UIAction *action) {}];
        unavailable.attributes = UIMenuElementAttributesDisabled;
        [actions addObject:unavailable];
    }
    [actions addObject:BooruAction(@"Add whole post", @"photo.on.rectangle", post, presenter, afterDismissal)];
    __weak UIViewController *weakPresenter = presenter;
    [actions addObject:[UIAction actionWithTitle:@"Booru settings" image:[UIImage systemImageNamed:@"gearshape"] identifier:nil
        handler:^(__unused UIAction *action) { afterDismissal(^{ BooruConfigure(weakPresenter, nil); }); }]];
    return [UIMenu menuWithTitle:@"Add to Booru" image:[UIImage systemImageNamed:@"plus.rectangle.on.rectangle"] identifier:nil options:0 children:actions];
}
