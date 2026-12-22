#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
__BEGIN_DECLS

// Returns the immutable capture scope. For a selected Reddit gallery image,
// displayedURL (when available) identifies the actual displayed member even
// if the view has omitted another gallery member.
NSDictionary *_Nullable ApolloBooruSelection(id link, BOOL wholePost, NSInteger index,
                                             NSURL *_Nullable displayedURL, BOOL collection);
NSURL *_Nullable ApolloBooruEndpoint(NSString *origin);

// The same request dictionary, including requestId, goes through either route.
// Completion is on the main queue. A nil receipt means acceptance is unknown.
void ApolloBooruSend(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                     NSURLSessionConfiguration *configuration,
                     void (^completion)(NSDictionary *_Nullable receipt, NSInteger status));

// After native acceptance, follow the same request using read-only status.
// The receipt callback receives the initial and final standing (or a failed
// status read). Intermediate unchanged pending states need no new UI notice.
void ApolloBooruSendFollowingStatus(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                                    NSURLSessionConfiguration *configuration, NSTimeInterval interval,
                                    void (^receipt)(NSDictionary *_Nullable receipt, NSInteger status, BOOL finished));

__END_DECLS
NS_ASSUME_NONNULL_END
