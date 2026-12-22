#import "ApolloBooruCapture.h"
#import <objc/message.h>

static id BooruProperty(id object, SEL selector) {
    return [object respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(object, selector) : nil;
}

static NSURLComponents *BooruHTTPSComponents(id value) {
    NSString *string = [value isKindOfClass:NSURL.class] ? [value absoluteString] : value;
    if (![string isKindOfClass:NSString.class]) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithString:string];
    if (![parts.scheme.lowercaseString isEqual:@"https"] || !parts.host.length || parts.user || parts.password) return nil;
    return parts;
}

NSURL *ApolloBooruEndpoint(NSString *origin) {
    NSURLComponents *parts = BooruHTTPSComponents([origin stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
    if (!parts || (parts.path.length && ![parts.path isEqual:@"/"]) || parts.query || parts.fragment) return nil;
    parts.path = @"/companion/v1/capture";
    return parts.URL;
}

static NSString *BooruPostURL(id link) {
    id permalink = BooruProperty(link, @selector(permalink));
    if ([permalink isKindOfClass:NSURL.class]) permalink = [permalink absoluteString];
    if (![permalink isKindOfClass:NSString.class]) return nil;
    if ([permalink hasPrefix:@"/"] && ![permalink hasPrefix:@"//"]) permalink = [@"https://www.reddit.com" stringByAppendingString:permalink];
    NSURLComponents *parts = BooruHTTPSComponents(permalink);
    if (![@[@"reddit.com", @"www.reddit.com", @"old.reddit.com", @"new.reddit.com", @"np.reddit.com"] containsObject:parts.host.lowercaseString ?: @""] || parts.port) return nil;
    // Only the submission permalink is a capture target. Strip comments and
    // tracking parameters, using the provider's stable submission ID.
    NSArray *path = parts.path.pathComponents;
    NSUInteger position = [path indexOfObject:@"comments"];
    if (position == NSNotFound || position + 1 >= path.count) return nil;
    NSString *postID = path[position + 1];
    NSCharacterSet *validID = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefghijklmnopqrstuvwxyz"];
    if (!postID.length || [postID rangeOfCharacterFromSet:validID.invertedSet].location != NSNotFound) return nil;
    return [NSString stringWithFormat:@"https://www.reddit.com/comments/%@/", postID];
}

static NSString *BooruGalleryID(id member) {
    id mediaID = [member isKindOfClass:NSDictionary.class] ? member[@"media_id"] : nil;
    return [mediaID isKindOfClass:NSString.class] && [mediaID length] ? mediaID : nil;
}

NSDictionary *ApolloBooruSelection(id link, BOOL wholePost, NSInteger index, NSURL *displayedURL, BOOL collection) {
    // The existing media menus resolve crossposts to the original media post.
    NSMutableArray *seen = [NSMutableArray array];
    while (link && ![seen containsObject:link]) {
        [seen addObject:link];
        id parent = BooruProperty(link, @selector(crosspostParent));
        if (!parent || [seen containsObject:parent]) break;
        link = parent;
    }
    NSString *post = BooruPostURL(link);
    if (!post) return nil;
    NSMutableDictionary *selection = [@{@"url": post} mutableCopy];
    NSURLComponents *context = BooruHTTPSComponents(BooruProperty(link, @selector(URL)));
    context.query = nil;
    context.fragment = nil;
    if (context.URL && ![context.URL.absoluteString isEqual:post]) selection[@"context_url"] = context.URL.absoluteString;
    if (wholePost) return selection;

    id order = BooruProperty(link, @selector(galleryData));
    if ([order isKindOfClass:NSDictionary.class]) order = order[@"items"];
    NSArray *members = [order isKindOfClass:NSArray.class] ? order : nil;
    if (!members.count) return collection || index != 0 ? nil : selection;

    if (!displayedURL) {
        id nativeGallery = BooruProperty(link, @selector(gallery));
        id nativeItems = BooruProperty(nativeGallery, @selector(items));
        if ([nativeItems isKindOfClass:NSArray.class] && [nativeItems count]) {
            if (index < 0 || (NSUInteger)index >= [nativeItems count]) return nil;
            id nativeImage = BooruProperty(nativeItems[index], @selector(image));
            id imageURL = BooruProperty(nativeImage, @selector(url));
            if ([imageURL isKindOfClass:NSURL.class]) displayedURL = imageURL;
            else if ([nativeItems count] != members.count) return nil;
        }
    }
    if (displayedURL) {
        // The Duo may omit unrenderable members. Match the filename stem back
        // to the actual Reddit metadata, never use its compacted view index.
        NSString *host = displayedURL.host.lowercaseString;
        if (![@[@"i.redd.it", @"preview.redd.it"] containsObject:host ?: @""]) return nil;
        NSString *stem = displayedURL.lastPathComponent.stringByDeletingPathExtension;
        index = NSNotFound;
        for (NSUInteger page = 0; page < members.count; page++) {
            if ([BooruGalleryID(members[page]) isEqual:stem]) {
                if (index != NSNotFound) return nil;
                index = (NSInteger)page;
            }
        }
    }
    if (index < 0 || (NSUInteger)index >= members.count) return nil;
    NSString *mediaID = BooruGalleryID(members[index]);
    if (!mediaID.length) return nil;
    selection[@"page"] = @(index);
    selection[@"attachment_id"] = mediaID;
    return selection;
}

@interface ApolloBooruNoRedirect : NSObject <NSURLSessionTaskDelegate>
@end
@implementation ApolloBooruNoRedirect
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completionHandler {
    // A configured capture origin may receive the bearer. Redirect targets may not.
    completionHandler(nil);
}
@end

static BOOL BooruConnectionFailure(NSError *error) {
    if (![error.domain isEqual:NSURLErrorDomain]) return NO;
    switch (error.code) {
        case NSURLErrorCannotFindHost:
        case NSURLErrorCannotConnectToHost:
        case NSURLErrorDNSLookupFailed:
        case NSURLErrorNetworkConnectionLost:
        case NSURLErrorNotConnectedToInternet:
        case NSURLErrorTimedOut: return YES;
        default: return NO;
    }
}

static void BooruSendRoute(NSDictionary *intent, NSData *body, NSURL *endpoint, NSURL *fallback, NSString *bearer,
                           NSURLSession *session, void (^completion)(NSDictionary *, NSInteger)) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:endpoint cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:[@"Bearer " stringByAppendingString:bearer] forHTTPHeaderField:@"Authorization"];
    [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (fallback && BooruConnectionFailure(error)) {
            BooruSendRoute(intent, body, fallback, nil, bearer, session, completion);
            return;
        }
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id receipt = !error && status >= 200 && status < 300 && data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![receipt isKindOfClass:NSDictionary.class] || ![receipt[@"requestId"] isEqual:intent[@"requestId"]] ||
            ![receipt[@"url"] isEqual:intent[@"url"]] ||
            ![(receipt[@"page"] ?: NSNull.null) isEqual:(intent[@"page"] ?: NSNull.null)] ||
            ![(receipt[@"attachment_id"] ?: NSNull.null) isEqual:(intent[@"attachment_id"] ?: NSNull.null)] ||
            ![receipt[@"state"] isKindOfClass:NSString.class]) receipt = nil;
        [session finishTasksAndInvalidate];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(receipt, status); });
    }] resume];
}

void ApolloBooruSend(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                     NSURLSessionConfiguration *configuration, void (^completion)(NSDictionary *, NSInteger)) {
    NSData *body = [NSJSONSerialization dataWithJSONObject:request options:0 error:nil];
    if (!body || !bearer.length || !BooruHTTPSComponents(fast) || !BooruHTTPSComponents(home)) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, 0); });
        return;
    }
    configuration.HTTPCookieStorage = nil;
    configuration.HTTPShouldSetCookies = NO;
    configuration.URLCredentialStorage = nil;
    configuration.URLCache = nil;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration delegate:[ApolloBooruNoRedirect new] delegateQueue:nil];
    BooruSendRoute(request, body, fast, [fast isEqual:home] ? nil : home, bearer, session, completion);
}

static BOOL BooruReceiptPending(NSDictionary *receipt) {
    NSString *state = receipt[@"state"];
    return [@[@"accepted", @"queued", @"pending", @"running"] containsObject:state ?: @""] ||
        ([state isEqual:@"saved"] && [receipt[@"source_retrying"] boolValue]);
}

static void BooruFollow(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                        NSURLSessionConfiguration *configuration, NSTimeInterval interval, BOOL initial,
                        void (^callback)(NSDictionary *, NSInteger, BOOL)) {
    ApolloBooruSend(request, fast, home, bearer, configuration, ^(NSDictionary *receipt, NSInteger status) {
        BOOL pending = BooruReceiptPending(receipt);
        if (initial || !pending) callback(receipt, status, !pending);
        if (!pending) return;
        NSMutableDictionary *statusRequest = [request mutableCopy];
        statusRequest[@"action"] = @"status";
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(interval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            BooruFollow(statusRequest, fast, home, bearer, configuration, interval, NO, callback);
        });
    });
}

void ApolloBooruSendFollowingStatus(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                                    NSURLSessionConfiguration *configuration, NSTimeInterval interval,
                                    void (^receipt)(NSDictionary *, NSInteger, BOOL)) {
    BooruFollow(request, fast, home, bearer, configuration, interval, YES, receipt);
}
