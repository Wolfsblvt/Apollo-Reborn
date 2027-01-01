#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ApolloBooruOperation : NSObject
// All operation transitions are on the main queue. Cancels the live request
// and prevents delayed status sends and their callbacks.
- (void)cancel;
@end

__BEGIN_DECLS

// Returns the immutable capture scope. For a selected Reddit gallery image,
// displayedURL (when available) identifies the actual displayed member even
// if the view has omitted another gallery member.
NSDictionary *_Nullable ApolloBooruSelection(id link, NSDictionary *_Nullable sourcePost, BOOL wholePost, NSInteger index,
                                             NSURL *_Nullable displayedURL, BOOL collection);
// Gallery View has the same source JSON and displayed URL, but no live RDKLink.
NSDictionary *_Nullable ApolloBooruSelectionForPostURL(NSURL *postURL, NSDictionary *_Nullable sourcePost,
                                                       BOOL wholePost, NSInteger index, NSURL *_Nullable displayedURL);
NSURL *_Nullable ApolloBooruEndpoint(NSString *origin);
NSString *_Nullable ApolloBooruContextURL(id _Nullable value);
NSString *_Nullable ApolloBooruPendingRequestKey(NSDictionary *selection);

// The same session factory is used by the production transport and native
// loopback redirect qualification. Its delegate refuses every redirect.
NSURLSession *ApolloBooruSession(NSURLSessionConfiguration *configuration);


// The same request dictionary, including requestId, goes through either route.
// Completion is on the main queue. A nil receipt means acceptance is unknown.
void ApolloBooruSend(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                     NSURLSessionConfiguration *configuration,
                     void (^completion)(NSDictionary *_Nullable receipt, NSInteger status));

// After native acceptance, follow the same request using read-only status.
// The receipt callback receives the initial and final standing (or a failed
// status read). Intermediate unchanged pending states need no new UI notice.
ApolloBooruOperation *ApolloBooruSendFollowingStatus(NSDictionary *request, NSURL *fast, NSURL *home, NSString *bearer,
                                    NSURLSessionConfiguration *configuration, NSTimeInterval interval,
                                    void (^receipt)(NSDictionary *_Nullable receipt, NSInteger status, BOOL finished));

// Normal capture entrance. Retains an opaque selection and pairing binding
// before any request. A mismatch returns nil and makes no network request
// unless the user explicitly chose a new occurrence in the current pairing.
// Confirmed saved receipts remove only their own retained occurrence.
ApolloBooruOperation *_Nullable ApolloBooruStartCapture(NSUserDefaults *defaults, NSDictionary *selection,
                                    NSURL *fast, NSURL *home, NSString *bearer, BOOL explicitNewOccurrence,
                                    BOOL *pairingMismatch, NSURLSessionConfiguration *configuration, NSTimeInterval interval,
                                    void (^receipt)(NSDictionary *_Nullable receipt, NSInteger status, BOOL finished));

__END_DECLS
NS_ASSUME_NONNULL_END
