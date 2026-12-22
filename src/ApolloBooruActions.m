#import "ApolloBooruActions.h"
#import "ApolloCommon.h"
#import "ApolloToast.h"
#import <Security/Security.h>

static CFStringRef const BooruService = CFSTR("app.apolloreborn.booru-capture");
static CFStringRef const BooruAccount = CFSTR("capture-configuration");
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
            field.text = existing[key] ?: ([key isEqual:@"home"] ? @"https://booru-capture.wolfsblvt.app" : nil);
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
        if (ready) {
            // A capture with an old pairing can need a second, explicit
            // decision. Wait for this settings sheet to leave the screen.
            dispatch_async(dispatch_get_main_queue(), ^{
                UIAlertController *sheet = weakAlert;
                id<UIViewControllerTransitionCoordinator> transition = sheet.transitionCoordinator;
                if (sheet.isBeingDismissed && transition && [transition animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) {
                    dispatch_async(dispatch_get_main_queue(), ^{ ready(configuration); });
                }]) return;
                if (sheet.presentingViewController) [sheet dismissViewControllerAnimated:YES completion:^{ ready(configuration); }];
                else ready(configuration);
            });
        } else ApolloShowToast(@"Booru settings saved");
    }]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void BooruCapture(NSDictionary *selection, NSDictionary *configuration, UIViewController *presenter, BOOL explicitNew);

static void BooruConfirmNewPairing(NSDictionary *selection, NSDictionary *configuration, UIViewController *presenter) {
    if (!presenter.viewIfLoaded.window || presenter.presentedViewController) {
        ApolloShowToastWithStyle(@"Booru pairing changed", @"Open the media menu again to choose a new capture.", ApolloToastStyleInfo, nil);
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Booru pairing changed"
        message:@"An unfinished capture for this selection belongs to a previous pairing. Restore that pairing to resume it, or add this selection as a new capture in the current library."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIViewController *weakPresenter = presenter;
    [alert addAction:[UIAlertAction actionWithTitle:@"Add new capture" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        BooruCapture(selection, configuration, weakPresenter, YES);
    }]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

// Reconcile the current configuration at the decision boundary. A second
// settings change while the pairing prompt was open needs a fresh selection.
static void BooruCapture(NSDictionary *selection, NSDictionary *configuration, UIViewController *presenter, BOOL explicitNew) {
    if (![BooruConfiguration() isEqual:configuration]) {
        ApolloShowToastWithStyle(@"Booru settings changed", @"Choose the capture action again.", ApolloToastStyleInfo, nil);
        return;
    }
    NSURL *fast = ApolloBooruEndpoint(configuration[@"fast"]);
    NSURL *home = ApolloBooruEndpoint(configuration[@"home"]);
    NSString *token = configuration[@"token"];
    if (!fast || !home || ![token isKindOfClass:NSString.class] || !token.length) {
        ApolloShowToastWithStyle(@"Booru setup incomplete", @"Open Booru settings to configure capture.", ApolloToastStyleError, nil);
        return;
    }
    NSString *key = ApolloBooruPendingRequestKey(selection);
    if (!key) return;
    if (!BooruInFlight) BooruInFlight = [NSMutableDictionary dictionary];
    if (BooruInFlight[key]) {
        ApolloShowToastWithStyle(@"Booru capture pending", @"Waiting for the receipt.", ApolloToastStyleInfo, nil);
        return;
    }
    __block BOOL observedAcceptance = NO;
    BOOL pairingMismatch = NO;
    ApolloBooruOperation *operation = ApolloBooruStartCapture(NSUserDefaults.standardUserDefaults, selection, fast, home, token, explicitNew,
        &pairingMismatch, NSURLSessionConfiguration.ephemeralSessionConfiguration, 10, ^(NSDictionary *receipt, NSInteger status, BOOL finished) {
        if (finished) [BooruInFlight removeObjectForKey:key];
        NSString *state = receipt[@"state"];
        if ([state isEqual:@"saved"] && ![receipt[@"source_retryable"] boolValue] && ![receipt[@"source_retrying"] boolValue]) {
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
    if (!operation) {
        if (pairingMismatch) BooruConfirmNewPairing(selection, configuration, presenter);
        else ApolloShowToastWithStyle(@"Couldn't start Booru capture", @"The retained capture is unavailable.", ApolloToastStyleError, nil);
        return;
    }
    BooruInFlight[key] = operation;
    ApolloShowToastWithStyle(@"Adding to Booru…", nil, ApolloToastStyleInfo, nil);
}

static UIAction *BooruAction(NSString *title, NSString *symbol, NSDictionary *selection, UIViewController *presenter,
                              void (^afterDismissal)(dispatch_block_t)) {
    __weak UIViewController *weakPresenter = presenter;
    return [UIAction actionWithTitle:title image:[UIImage systemImageNamed:symbol] identifier:nil handler:^(__unused UIAction *action) {
        afterDismissal(^{
            NSDictionary *configuration = BooruConfiguration();
            if (configuration) BooruCapture(selection, configuration, weakPresenter, NO);
            else BooruConfigure(weakPresenter, ^(NSDictionary *configured) { BooruCapture(selection, configured, weakPresenter, NO); });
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
