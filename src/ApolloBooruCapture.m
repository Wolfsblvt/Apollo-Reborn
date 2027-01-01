#import "ApolloBooruCapture.h"
#import <objc/message.h>
#import <CommonCrypto/CommonDigest.h>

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

static NSString *BooruPostURLFromValue(id permalink) {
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

static NSString *BooruPostURL(id link) {
    return BooruPostURLFromValue(BooruProperty(link, @selector(permalink)));
}

static NSString *BooruGalleryID(id member) {
    id mediaID = [member isKindOfClass:NSDictionary.class] ? member[@"media_id"] : nil;
    return [mediaID isKindOfClass:NSString.class] && [mediaID length] ? mediaID : nil;
}

static NSString *BooruMatch(NSString *value, NSString *pattern) {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:value options:0 range:NSMakeRange(0, value.length)];
    if (!match || match.numberOfRanges < 2) return nil;
    return [value substringWithRange:[match rangeAtIndex:1]];
}

static BOOL BooruPositiveID(NSString *value) {
    return value.length && value.longLongValue > 0 && [[NSString stringWithFormat:@"%lld", value.longLongValue] isEqual:value];
}

// Match the receiver's CaptureContext public post/creator identities. All
// other paths and query parameters are private or unclassified by default.
NSString *ApolloBooruContextURL(id value) {
    NSURLComponents *parts = BooruHTTPSComponents(value);
    if (!parts) return nil;
    NSString *host = parts.host.lowercaseString;
    NSString *path = parts.percentEncodedPath ?: @"";
    NSString *identifier;
    if (!parts.port) {
        if ([@[@"gelbooru.com", @"www.gelbooru.com"] containsObject:host] && [path isEqual:@"/index.php"]) {
            NSMutableDictionary *query = [NSMutableDictionary dictionary];
            for (NSURLQueryItem *item in parts.queryItems) {
                if (!query[item.name] && item.value) query[item.name] = item.value;
            }
            identifier = query[@"id"];
            if ([query[@"page"] isEqual:@"post"] && [query[@"s"] isEqual:@"view"] && BooruPositiveID(identifier))
                return [@"https://gelbooru.com/index.php?page=post&s=view&id=" stringByAppendingString:identifier];
        } else if ([@[@"pixiv.net", @"www.pixiv.net"] containsObject:host]) {
            identifier = BooruMatch(path, @"^/(?:en/)?artworks/([1-9][0-9]*)/?$");
            if (BooruPositiveID(identifier)) return [@"https://www.pixiv.net/artworks/" stringByAppendingString:identifier];
            NSString *creator = BooruMatch(path, @"^/(?:en/)?(users/[0-9]+(?:/(?:artworks|illustrations|manga))?)/?$");
            if (creator) return [@"https://www.pixiv.net/" stringByAppendingString:creator];
        } else if ([@[@"reddit.com", @"www.reddit.com", @"old.reddit.com", @"new.reddit.com", @"np.reddit.com", @"redd.it"] containsObject:host]) {
            identifier = [host isEqual:@"redd.it"] ? BooruMatch(path, @"^/([a-z0-9]+)/?$") :
                (BooruMatch(path, @"^/(?:(?:r|u|user)/[A-Za-z0-9_]+/)?comments/([a-z0-9]+)(?:/[^/]+)?/?$") ?: BooruMatch(path, @"^/gallery/([a-z0-9]+)/?$"));
            if (identifier) return [NSString stringWithFormat:@"https://www.reddit.com/comments/%@/", identifier];
        } else if ([@[@"x.com", @"www.x.com", @"mobile.x.com", @"twitter.com", @"www.twitter.com", @"mobile.twitter.com"] containsObject:host]) {
            identifier = BooruMatch(path, @"^/(?:[A-Za-z0-9_]{1,15}|i/web)/status/([1-9][0-9]{0,18})(?:/(?:photo|video)/[1-9][0-9]*)?/?$");
            if (BooruPositiveID(identifier)) return [@"https://x.com/i/web/status/" stringByAppendingString:identifier];
        } else if ([@[@"nhentai.net", @"www.nhentai.net"] containsObject:host]) {
            identifier = BooruMatch(path, @"^/g/([1-9][0-9]*)/?$");
            if (BooruPositiveID(identifier)) return [NSString stringWithFormat:@"https://nhentai.net/g/%@/", identifier];
        } else if ([host isEqual:@"fanbox.cc"] || [host hasSuffix:@".fanbox.cc"]) {
            NSString *creator = BooruMatch(host, @"^([a-z0-9_-]+)\\.fanbox\\.cc$");
            if ([host isEqual:@"fanbox.cc"] || [host isEqual:@"www.fanbox.cc"]) {
                creator = BooruMatch(path, @"^/@([a-z0-9_-]+)(?:/.*)?$");
                if (creator) path = [path substringFromIndex:2 + creator.length];
            }
            if (creator && ![creator isEqual:@"www"]) {
                NSString *base = [NSString stringWithFormat:@"https://%@.fanbox.cc/", creator];
                identifier = BooruMatch(path, @"^/posts/([1-9][0-9]*)/?$");
                if (BooruPositiveID(identifier)) return [base stringByAppendingFormat:@"posts/%@", identifier];
                if ([@[@"", @"/", @"/posts", @"/posts/"] containsObject:path]) return base;
            }
        } else if (BooruMatch(host, @"^((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.)+[a-z][a-z0-9-]*[a-z0-9])$") &&
                   ![host hasSuffix:@".local"] && ![host hasSuffix:@".localhost"] && ![host hasSuffix:@".internal"]) {
            identifier = BooruMatch(path, @"^/(?:@[A-Za-z0-9_]+(?:@[A-Za-z0-9.-]+)?|(?:web/)?statuses|users/[A-Za-z0-9_]+(?:@[A-Za-z0-9.-]+)?/statuses)/([1-9][0-9]{0,39})/?$");
            if (identifier) return [NSString stringWithFormat:@"https://%@/statuses/%@", host, identifier];
        }
    }
    parts.path = @"";
    parts.query = nil;
    parts.fragment = nil;
    parts.host = host;
    return parts.URL.absoluteString;
}

static NSString *BooruDigest(NSData *canonical) {
    if (!canonical) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(canonical.bytes, (CC_LONG)canonical.length, digest);
    NSMutableString *key = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger i = 0; i < sizeof(digest); i++) [key appendFormat:@"%02x", digest[i]];
    return key;
}

NSString *ApolloBooruPendingRequestKey(NSDictionary *selection) {
    NSData *canonical = [NSJSONSerialization dataWithJSONObject:selection options:NSJSONWritingSortedKeys error:nil];
    return BooruDigest(canonical);
}

static NSString *BooruPairingBinding(NSString *bearer) {
    if (![bearer isKindOfClass:NSString.class] || !bearer.length) return nil;
    // Capture credentials are high-entropy pairing tokens. Domain-separate
    // the fingerprint from selection keys and never persist the token itself.
    NSData *credential = [[@"Apollo Booru pairing v1:" stringByAppendingString:bearer] dataUsingEncoding:NSUTF8StringEncoding];
    return BooruDigest(credential);
}

static NSString *BooruRedditImageID(NSURL *url) {
    if (![@[@"i.redd.it", @"preview.redd.it"] containsObject:url.host.lowercaseString ?: @""]) return nil;
    return url.lastPathComponent.stringByDeletingPathExtension;
}

static NSDictionary *BooruSelection(NSString *post, id link, NSDictionary *sourcePost,
                                    BOOL wholePost, NSInteger index, NSURL *displayedURL, BOOL collection) {
    if (!post) return nil;
    NSMutableDictionary *selection = [@{@"url": post} mutableCopy];
    NSString *context = ApolloBooruContextURL(sourcePost[@"url_overridden_by_dest"] ?: sourcePost[@"url"] ?: BooruProperty(link, @selector(URL)));
    if (context && ![context isEqual:post]) selection[@"context_url"] = context;
    if (wholePost) return selection;

    id order = sourcePost[@"gallery_data"] ?: BooruProperty(link, @selector(galleryData));
    if ([order isKindOfClass:NSDictionary.class]) order = order[@"items"];
    NSArray *members = [order isKindOfClass:NSArray.class] ? order : nil;
    id nativeGallery = BooruProperty(link, @selector(gallery));
    id nativeItems = BooruProperty(nativeGallery, @selector(items));
    if (!members.count) {
        // A rendered count of one does not prove a single source attachment.
        // Require positive source JSON evidence for a direct image post; a
        // gallery thumbnail can itself have a direct i.redd.it URL.
        if (collection || index != 0 || [sourcePost[@"is_gallery"] boolValue] || sourcePost[@"gallery_data"] ||
            sourcePost[@"media_metadata"] || order || nativeGallery) return nil;
        BOOL imagePost = [sourcePost[@"post_hint"] isEqual:@"image"] ||
            ([sourcePost[@"is_gallery"] isKindOfClass:NSNumber.class] && ![sourcePost[@"is_gallery"] boolValue]);
        if (!imagePost) return nil;
        id original = sourcePost[@"url_overridden_by_dest"] ?: sourcePost[@"url"] ?: BooruProperty(link, @selector(URL));
        NSURL *originalURL = [original isKindOfClass:NSURL.class] ? original : ([original isKindOfClass:NSString.class] ? [NSURL URLWithString:original] : nil);
        NSString *stem = BooruRedditImageID(originalURL);
        BOOL direct = stem.length && [originalURL.host.lowercaseString isEqual:@"i.redd.it"] &&
            [@[@"jpg", @"jpeg", @"png", @"webp", @"gif"] containsObject:originalURL.pathExtension.lowercaseString ?: @""];
        if (direct && (!displayedURL || [stem isEqual:BooruRedditImageID(displayedURL)])) return selection;
        // A non-Reddit direct file can also be a genuinely single image. The
        // source must positively identify an image post and the view must
        // identify that same linked file, rather than a provider album.
        if ([sourcePost[@"post_hint"] isEqual:@"image"] && [originalURL isEqual:displayedURL] &&
            [@[@"jpg", @"jpeg", @"png", @"webp", @"gif"] containsObject:originalURL.pathExtension.lowercaseString ?: @""]) return selection;
        return nil;
    }

    if (!displayedURL) {
        if ([nativeItems isKindOfClass:NSArray.class] && [nativeItems count]) {
            if (index < 0 || (NSUInteger)index >= [nativeItems count]) return nil;
            id nativeImage = BooruProperty(nativeItems[index], @selector(image));
            id imageURL = BooruProperty(nativeImage, @selector(url));
            if ([imageURL isKindOfClass:NSURL.class]) displayedURL = imageURL;
        }
    }
    // The renderer may omit unrenderable members. Match the actual displayed
    // filename stem against the source order; never use a bare view position.
    NSString *stem = BooruRedditImageID(displayedURL);
    if (!stem.length) return nil;
    index = NSNotFound;
    for (NSUInteger page = 0; page < members.count; page++) {
        if ([BooruGalleryID(members[page]) isEqual:stem]) {
            if (index != NSNotFound) return nil;
            index = (NSInteger)page;
        }
    }
    if (index < 0 || (NSUInteger)index >= members.count) return nil;
    NSString *mediaID = BooruGalleryID(members[index]);
    if (!mediaID.length) return nil;
    selection[@"page"] = @(index);
    selection[@"attachment_id"] = mediaID;
    return selection;
}

NSDictionary *ApolloBooruSelectionForPostURL(NSURL *postURL, NSDictionary *sourcePost,
                                             BOOL wholePost, NSInteger index, NSURL *displayedURL) {
    NSString *post = BooruPostURLFromValue(postURL);
    return BooruSelection(post, nil, sourcePost, wholePost, index, displayedURL, NO);
}

NSDictionary *ApolloBooruSelection(id link, NSDictionary *sourcePost, BOOL wholePost, NSInteger index,
                                   NSURL *displayedURL, BOOL collection) {
    // The existing media menus resolve crossposts to the original media post.
    NSMutableArray *seen = [NSMutableArray array];
    while (link && ![seen containsObject:link]) {
        [seen addObject:link];
        id parent = BooruProperty(link, @selector(crosspostParent));
        if (!parent || [seen containsObject:parent]) break;
        id parents = sourcePost[@"crosspost_parent_list"];
        sourcePost = [parents isKindOfClass:NSArray.class] && [[parents firstObject] isKindOfClass:NSDictionary.class] ? [parents firstObject] : nil;
        link = parent;
    }
    return BooruSelection(BooruPostURL(link), link, sourcePost, wholePost, index, displayedURL, collection);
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

NSURLSession *ApolloBooruSession(NSURLSessionConfiguration *configuration) {
    configuration.HTTPCookieStorage = nil;
    configuration.HTTPShouldSetCookies = NO;
    configuration.URLCredentialStorage = nil;
    configuration.URLCache = nil;
    return [NSURLSession sessionWithConfiguration:configuration delegate:[ApolloBooruNoRedirect new] delegateQueue:nil];
}

@interface ApolloBooruOperation ()
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic) BOOL cancelled;
@end

@implementation ApolloBooruOperation
- (void)cancel {
    self.cancelled = YES;
    [self.session invalidateAndCancel];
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
                           ApolloBooruOperation *operation, void (^completion)(NSDictionary *, NSInteger)) {
    if (operation.cancelled) return;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:endpoint cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:[@"Bearer " stringByAppendingString:bearer] forHTTPHeaderField:@"Authorization"];
    [[operation.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (operation.cancelled) return;
            if (fallback && BooruConnectionFailure(error)) {
                BooruSendRoute(intent, body, fallback, nil, bearer, operation, completion);
                return;
            }
            NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
            id receipt = !error && status >= 200 && status < 300 && data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if (![receipt isKindOfClass:NSDictionary.class] || ![receipt[@"requestId"] isEqual:intent[@"requestId"]] ||
                ![receipt[@"url"] isEqual:intent[@"url"]] ||
                ![(receipt[@"page"] ?: NSNull.null) isEqual:(intent[@"page"] ?: NSNull.null)] ||
                ![(receipt[@"attachment_id"] ?: NSNull.null) isEqual:(intent[@"attachment_id"] ?: NSNull.null)] ||
                ![receipt[@"state"] isKindOfClass:NSString.class]) receipt = nil;
            completion(receipt, status);
        });
    }] resume];
}

static void BooruSend(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                      ApolloBooruOperation *operation, void (^completion)(NSDictionary *, NSInteger)) {
    if (operation.cancelled) return;
    NSData *body = [NSJSONSerialization dataWithJSONObject:request options:0 error:nil];
    if (!body || !bearer.length || !BooruHTTPSComponents(fast) || !BooruHTTPSComponents(home)) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (!operation.cancelled) completion(nil, 0); });
        return;
    }
    BooruSendRoute(request, body, fast, [fast isEqual:home] ? nil : home, bearer, operation, completion);
}

void ApolloBooruSend(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                     NSURLSessionConfiguration *configuration, void (^completion)(NSDictionary *, NSInteger)) {
    ApolloBooruOperation *operation = [ApolloBooruOperation new];
    operation.session = ApolloBooruSession(configuration);
    BooruSend(request, fast, home, bearer, operation, ^(NSDictionary *receipt, NSInteger status) {
        [operation.session finishTasksAndInvalidate];
        completion(receipt, status);
    });
}

static BOOL BooruReceiptPending(NSDictionary *receipt) {
    NSString *state = receipt[@"state"];
    return [@[@"accepted", @"queued", @"pending", @"running"] containsObject:state ?: @""] ||
        ([state isEqual:@"saved"] && [receipt[@"source_retrying"] boolValue]);
}

static void BooruFollow(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                        ApolloBooruOperation *operation, NSTimeInterval interval, BOOL initial,
                        void (^callback)(NSDictionary *, NSInteger, BOOL)) {
    BooruSend(request, fast, home, bearer, operation, ^(NSDictionary *receipt, NSInteger status) {
        BOOL pending = BooruReceiptPending(receipt);
        if (initial || !pending) callback(receipt, status, !pending);
        if (operation.cancelled) return;
        if (!pending) {
            [operation.session finishTasksAndInvalidate];
            return;
        }
        NSMutableDictionary *statusRequest = [request mutableCopy];
        statusRequest[@"action"] = @"status";
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(interval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!operation.cancelled) BooruFollow(statusRequest, fast, home, bearer, operation, interval, NO, callback);
        });
    });
}

ApolloBooruOperation *ApolloBooruSendFollowingStatus(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                                    NSURLSessionConfiguration *configuration, NSTimeInterval interval,
                                    void (^receipt)(NSDictionary *, NSInteger, BOOL)) {
    ApolloBooruOperation *operation = [ApolloBooruOperation new];
    operation.session = ApolloBooruSession(configuration);
    BooruFollow(request, fast, home, bearer, operation, interval, YES, receipt);
    return operation;
}

// Preference values are arrays because a user can deliberately capture the
// same selection into a replacement pairing while the original is unfinished.
// Looking up the selection first makes a changed pairing a visible decision.
static NSString *const BooruPendingKey = @"WolfBooruPendingCaptures";

ApolloBooruOperation *ApolloBooruStartCapture(NSUserDefaults *defaults, NSDictionary *selection,
                                    NSURL *fast, NSURL *home, NSString *bearer, BOOL explicitNewOccurrence,
                                    BOOL *pairingMismatch, NSURLSessionConfiguration *configuration, NSTimeInterval interval,
                                    void (^receipt)(NSDictionary *, NSInteger, BOOL)) {
    if (pairingMismatch) *pairingMismatch = NO;
    NSString *key = ApolloBooruPendingRequestKey(selection);
    NSString *binding = BooruPairingBinding(bearer);
    if (!key || !binding || !BooruHTTPSComponents(fast) || !BooruHTTPSComponents(home)) return nil;

    NSMutableDictionary *pending = [[defaults dictionaryForKey:BooruPendingKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    id stored = pending[key];
    if (stored && ![stored isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *occurrences = [stored mutableCopy] ?: [NSMutableArray array];
    NSDictionary *matched = nil;
    for (NSDictionary *occurrence in occurrences) {
        if (![occurrence isKindOfClass:NSDictionary.class] || ![occurrence[@"requestId"] isKindOfClass:NSString.class] ||
            ![occurrence[@"pairing"] isKindOfClass:NSString.class]) return nil;
        if ([occurrence[@"pairing"] isEqual:binding]) {
            matched = occurrence;
            break;
        }
    }
    if (!matched && occurrences.count && !explicitNewOccurrence) {
        if (pairingMismatch) *pairingMismatch = YES;
        return nil;
    }

    NSString *requestID = matched[@"requestId"] ?: NSUUID.UUID.UUIDString;
    NSMutableDictionary *request = [selection mutableCopy];
    request[@"action"] = matched ? @"retry" : @"submit";
    request[@"requestId"] = requestID;
    if (!matched) {
        [occurrences addObject:@{@"requestId": requestID, @"pairing": binding}];
        pending[key] = occurrences;
        [defaults setObject:pending forKey:BooruPendingKey];
    }

    return ApolloBooruSendFollowingStatus(request, fast, home, bearer, configuration, interval, ^(NSDictionary *result, NSInteger status, BOOL finished) {
        if (finished && [result[@"state"] isEqual:@"saved"] && ![result[@"source_retryable"] boolValue] && ![result[@"source_retrying"] boolValue]) {
            NSMutableDictionary *current = [[defaults dictionaryForKey:BooruPendingKey] mutableCopy];
            NSMutableArray *retained = [current[key] mutableCopy];
            [retained removeObject:@{@"requestId": requestID, @"pairing": binding}];
            if (retained.count) current[key] = retained;
            else [current removeObjectForKey:key];
            [defaults setObject:current forKey:BooruPendingKey];
        }
        receipt(result, status, finished);
    });
}
