#import <UIKit/UIKit.h>
#import "ApolloBooruCapture.h"

__BEGIN_DECLS

// Actions are constructed from snapshotted selections; the caller owns the
// native menu's dismissal lifecycle and supplies its existing scheduling hook.
UIMenu *ApolloBooruMenu(NSDictionary *image, NSDictionary *post, UIViewController *presenter,
                        void (^afterDismissal)(dispatch_block_t action));

__END_DECLS
