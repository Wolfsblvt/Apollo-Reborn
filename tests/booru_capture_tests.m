#import <Foundation/Foundation.h>
#import "ApolloBooruCapture.h"

@interface FixtureLink : NSObject
@property (nonatomic, copy) NSString *permalink;
@property (nonatomic, copy) NSURL *URL;
@property (nonatomic, copy) NSArray *galleryData;
@property (nonatomic, strong) FixtureLink *crosspostParent;
@end
@implementation FixtureLink
@end

static NSURL *receiver;
static BOOL failFast;
static BOOL failTLS;
static BOOL loseFastReply;
static NSUInteger fastAttempts;
static NSUInteger homeAttempts;

// Test-only HTTPS-name mapping. The real request from Apollo's URL session
// is forwarded to the local generated HTTP receiver, with its headers and
// serialized body intact. Production keeps native HTTPS and no redirects.
@interface FixtureTransport : NSURLProtocol
@end
@implementation FixtureTransport
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    return [@[@"fast.invalid", @"home.invalid"] containsObject:request.URL.host ?: @""];
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    BOOL fast = [self.request.URL.host isEqual:@"fast.invalid"];
    if (fast) fastAttempts++; else homeAttempts++;
    if (fast && failFast) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotConnectToHost userInfo:nil]];
        return;
    }
    if (fast && failTLS) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorServerCertificateUntrusted userInfo:nil]];
        return;
    }
    NSMutableURLRequest *forward = [self.request mutableCopy];
    forward.URL = [receiver URLByAppendingPathComponent:@"companion/v1/capture"];
    // URLSession can present a body stream to a custom protocol.
    if (!forward.HTTPBody && forward.HTTPBodyStream) {
        NSInputStream *stream = forward.HTTPBodyStream;
        NSMutableData *body = [NSMutableData data];
        [stream open];
        uint8_t bytes[4096];
        NSInteger count;
        while ((count = [stream read:bytes maxLength:sizeof(bytes)]) > 0) [body appendBytes:bytes length:(NSUInteger)count];
        [stream close];
        forward.HTTPBodyStream = nil;
        forward.HTTPBody = body;
    }
    [[NSURLSession.sharedSession dataTaskWithRequest:forward completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) { [self.client URLProtocol:self didFailWithError:error]; return; }
        if (fast && loseFastReply) {
            [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNetworkConnectionLost userInfo:nil]];
            return;
        }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSURLResponse *mapped = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:http.statusCode HTTPVersion:@"HTTP/1.1" headerFields:http.allHeaderFields];
        [self.client URLProtocol:self didReceiveResponse:mapped cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        [self.client URLProtocol:self didLoadData:data];
        [self.client URLProtocolDidFinishLoading:self];
    }] resume];
}
- (void)stopLoading {}
@end

static void require(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "%s\n", message.UTF8String); exit(1); }
}

static NSDictionary *send(NSDictionary *selection, NSString *requestID, NSString *action, NSInteger expectedStatus) {
    NSMutableDictionary *request = [selection mutableCopy];
    request[@"requestId"] = requestID;
    request[@"action"] = action;
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.protocolClasses = @[FixtureTransport.class];
    __block BOOL done = NO;
    __block NSDictionary *result;
    ApolloBooruSend(request, ApolloBooruEndpoint(@"https://fast.invalid"), ApolloBooruEndpoint(@"https://home.invalid"), @"generated-fixture-token", configuration,
        ^(NSDictionary *receipt, NSInteger status) {
            require(status == expectedStatus, @"Unexpected generated receiver status");
            result = receipt;
            done = YES;
        });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!done && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    require(done, @"No capture completion");
    return result;
}

static NSInteger redirectStatus(NSURLSession *session, NSString *path) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[receiver URLByAppendingPathComponent:path]];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [@"redirect qualification" dataUsingEncoding:NSUTF8StringEncoding];
    [request setValue:@"Bearer generated-fixture-token" forHTTPHeaderField:@"Authorization"];
    __block BOOL done = NO;
    __block NSInteger result;
    [[session dataTaskWithRequest:request completionHandler:^(__unused NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            require(!error, @"Native redirect specimen connection failed");
            result = ((NSHTTPURLResponse *)response).statusCode;
            done = YES;
        });
    }] resume];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!done && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    require(done, @"Native redirect specimen did not settle");
    [session finishTasksAndInvalidate];
    return result;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        require(argc == 2, @"Generated receiver origin required");
        receiver = [NSURL URLWithString:[NSString stringWithUTF8String:argv[1]]];
        FixtureLink *link = [FixtureLink new];
        link.permalink = @"/r/generated/comments/abc123/title/";
        link.URL = [NSURL URLWithString:@"https://gelbooru.com/index.php?page=post&s=view&id=123&token=generated-private#fragment"];
        NSMutableArray *gallery = [NSMutableArray array];
        for (NSInteger page = 0; page < 20; page++) [gallery addObject:@{@"media_id": [NSString stringWithFormat:@"media%ld", (long)page]}];
        link.galleryData = gallery;
        NSURL *displayed = [NSURL URLWithString:@"https://preview.redd.it/media6.jpg?width=140"];
        NSDictionary *image = ApolloBooruSelection(link, nil, NO, 6, displayed, YES);
        NSDictionary *whole = ApolloBooruSelection(link, nil, YES, 0, nil, YES);
        require([image[@"page"] isEqual:@6] && [image[@"attachment_id"] isEqual:@"media6"], @"Wrong gallery item");
        require(!whole[@"page"] && !whole[@"attachment_id"], @"Whole post must omit selectors");
        NSDictionary *filtered = ApolloBooruSelection(link, nil, NO, 3, displayed, YES);
        require([filtered isEqual:image], @"Compacted Duo index must resolve through provider identity");
        require(!ApolloBooruSelection(link, nil, NO, 3, [NSURL URLWithString:@"https://preview.redd.it/unknown.jpg"], YES), @"Unknown image must not select a different item");
        require(!ApolloBooruSelection(link, nil, NO, 20, nil, YES), @"Bare gallery position must not select an unobserved member");
        link.galleryData = nil;
        NSDictionary *source = @{@"is_gallery": @YES, @"gallery_data": @{@"items": gallery}};
        require([ApolloBooruSelection(link, source, NO, 0, displayed, NO) isEqual:image], @"One rendered member of a source gallery must keep its source position");
        require(!ApolloBooruSelection(link, @{@"is_gallery": @YES}, NO, 0, displayed, NO), @"Missing gallery order must not become whole-post capture");
        require(!ApolloBooruSelection(link, nil, NO, 0, displayed, NO), @"One rendered member without source metadata must not become whole-post capture");
        require([ApolloBooruSelection(link, @{@"is_gallery": @YES}, YES, 0, nil, NO) isEqual:whole], @"Whole-post action should still work when source order is missing");
        link.URL = [NSURL URLWithString:@"https://i.redd.it/single123.jpg"];
        require(!ApolloBooruSelection(link, nil, NO, 0, [NSURL URLWithString:@"https://preview.redd.it/single123.jpg"], NO),
                @"A matching displayed thumbnail without positive source evidence must not authorize the whole post");
        NSDictionary *single = ApolloBooruSelection(link, @{@"post_hint": @"image"}, NO, 0, [NSURL URLWithString:@"https://preview.redd.it/single123.jpg"], NO);
        require(single && !single[@"page"] && !single[@"attachment_id"], @"A directly identified single-image post must remain capturable");
        require([image[@"context_url"] isEqual:@"https://gelbooru.com/index.php?page=post&s=view&id=123"], @"Gelbooru post identity lost or leaked query");
        require([ApolloBooruContextURL(@"https://unknown.invalid/access/GENERATED_SECRET?token=SECRET") isEqual:@"https://unknown.invalid"], @"Unknown access path leaked");
        require([ApolloBooruContextURL(@"https://www.pixiv.net/en/artworks/123?tracking=secret") isEqual:@"https://www.pixiv.net/artworks/123"], @"Pixiv identity lost");
        require([ApolloBooruContextURL(@"https://www.pixiv.net/en/users/123/manga?ref=secret") isEqual:@"https://www.pixiv.net/users/123/manga"], @"Pixiv creator listing identity lost");
        require([ApolloBooruContextURL(@"https://twitter.com/artist/status/123/photo/2?s=secret") isEqual:@"https://x.com/i/web/status/123"], @"Twitter identity lost");
        require([ApolloBooruContextURL(@"https://baraag.net/@artist/123?access=secret") isEqual:@"https://baraag.net/statuses/123"], @"Mastodon identity lost");
        require([ApolloBooruContextURL(@"https://www.fanbox.cc/@artist/posts/123?ref=secret") isEqual:@"https://artist.fanbox.cc/posts/123"], @"FANBOX identity lost");
        require([ApolloBooruContextURL(@"https://nhentai.net/g/123/?ref=secret") isEqual:@"https://nhentai.net/g/123/"], @"Gallery identity lost");
        NSURL *fast = ApolloBooruEndpoint(@"https://fast.invalid");
        NSURL *home = ApolloBooruEndpoint(@"https://home.invalid");
        NSString *key = ApolloBooruPendingRequestKey(image, fast, home);
        require(key.length == 64 && [key isEqual:ApolloBooruPendingRequestKey(image, fast, home)] &&
                ![key isEqual:ApolloBooruPendingRequestKey(whole, fast, home)] && ![key isEqual:ApolloBooruPendingRequestKey(image, home, home)], @"Retained request key must be opaque, stable and scope-bound");
        require(!ApolloBooruEndpoint(@"http://fast.invalid") && !ApolloBooruEndpoint(@"https://user@fast.invalid") && !ApolloBooruEndpoint(@"https://fast.invalid/other"), @"Unsafe endpoint accepted");

        require([send(image, @"fixture-image-1", @"submit", 200)[@"state"] isEqual:@"pending"], @"Image receipt lost");
        failFast = YES;
        require([send(image, @"fixture-image-1", @"retry", 200)[@"state"] isEqual:@"accepted"], @"Same-ID fallback retry failed");
        failFast = NO;
        require([send(whole, @"fixture-whole-1", @"submit", 200)[@"state"] isEqual:@"accepted"], @"Whole-post receipt lost");
        require(!send(image, @"fixture-conflict", @"submit", 409), @"HTTP refusal became acceptance");
        require(!send(image, @"fixture-wrong-id", @"submit", 200), @"Mismatched receipt became acceptance");
        failTLS = YES;
        require(!send(image, @"fixture-tls", @"submit", 0), @"TLS refusal became acceptance");
        failTLS = NO;
        loseFastReply = YES;
        require([send(image, @"fixture-lost-reply", @"submit", 200)[@"state"] isEqual:@"accepted"], @"Lost response fallback failed");
        require(fastAttempts == 7 && homeAttempts == 2, @"Fallback occurred without a connection failure");
        loseFastReply = NO;
        NSMutableDictionary *mismatch = [image mutableCopy];
        mismatch[@"requestId"] = @"fixture-late-mismatch";
        mismatch[@"action"] = @"submit";
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.protocolClasses = @[FixtureTransport.class];
        NSMutableArray *states = [NSMutableArray array];
        __block BOOL settled = NO;
        ApolloBooruSendFollowingStatus(mismatch, ApolloBooruEndpoint(@"https://fast.invalid"), ApolloBooruEndpoint(@"https://home.invalid"),
            @"generated-fixture-token", configuration, 0.1, ^(NSDictionary *receipt, NSInteger status, BOOL finished) {
                require(status == 200 && receipt, @"Status follow-up did not reach the generated receiver");
                [states addObject:receipt[@"state"]];
                settled = finished;
            });
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
        while (!settled && deadline.timeIntervalSinceNow > 0) {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        }
        require(settled && [states isEqual:@[@"accepted", @"failed"]], @"Accepted selector mismatch did not surface later failure");
        require(fastAttempts == 9 && homeAttempts == 2, @"Status must use the same route and scope");
        NSMutableDictionary *cancelRequest = [image mutableCopy];
        cancelRequest[@"requestId"] = @"fixture-cancel";
        cancelRequest[@"action"] = @"submit";
        __block ApolloBooruOperation *operation;
        __block NSUInteger callbacks = 0;
        operation = ApolloBooruSendFollowingStatus(cancelRequest, fast, home, @"generated-fixture-token", configuration, 0.25,
            ^(NSDictionary *receipt, NSInteger status, BOOL finished) {
                require(!finished && [receipt[@"state"] isEqual:@"accepted"], @"Cancelled capture must start from a retained receipt");
                callbacks++;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [operation cancel];
                    operation = nil;
                });
            });
        deadline = [NSDate dateWithTimeIntervalSinceNow:10];
        while (!callbacks && deadline.timeIntervalSinceNow > 0) {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        }
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.4]];
        require(callbacks == 1 && fastAttempts == 10 && homeAttempts == 2, @"Old configuration sent another status after cancellation");

        // Real URLSession redirect handling, without the fixture URLProtocol.
        // The positive control reaches the generated target; the production
        // session factory must stop on the 307 before sending to that target.
        require(redirectStatus([NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration], @"redirect-control") == 204,
                @"Redirect positive control did not reach the target");
        require(redirectStatus(ApolloBooruSession(NSURLSessionConfiguration.ephemeralSessionConfiguration), @"redirect-protected") == 307,
                @"Capture session failed to refuse a real redirect");
        puts("Booru capture client: image, whole post, identity, retry and route checks passed");
    }
    return 0;
}
