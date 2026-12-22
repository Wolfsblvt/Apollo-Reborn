# Add to Booru

## Meaning

The fork's media menus can submit a Reddit post or one exact gallery member to a compatible Booru capture receiver. This describes the client configuration and the meaning of its receipts. The receiver is responsible for retrieving the highest-quality media and resolving linked sources.

## Using the action

Hold an image in a feed gallery or the Duo post's media column, or use the full-screen image menu. Open **Add to Booru**, then choose **Add this image** or **Add whole post**. A gallery overview offers whole-post capture. An image whose native gallery identity cannot be determined has its individual action disabled.

On first use, provide the HTTPS tailnet origin and capture-only token supplied by the receiver operator. Home starts with `https://booru-capture.wolfsblvt.app`; both origins can be edited. Each origin is just the scheme and host, with an optional port. The client adds `/companion/v1/capture`. **Booru settings** in the same menu allows changing either origin or the token. Configuration lives in a device-only Keychain item and the token field is blank when editing.

The client sends the Reddit permalink, a linked public source identity when available, and for a selected gallery image its zero-based source page and Reddit `media_id`. A compacted gallery still matches the displayed member against the original source order. The individual action can use an unselected request only when the source is established as one direct image. It does not upload the view's image or preview. Known public provider links retain their required identity parameters. Unrecognized links contribute only their HTTPS origin. A connection failure on the tailnet route retries through Home using the same serialized request. Every HTTP refusal and TLS failure returns to the user; redirects are refused.

**Saved to Booru** means the receiver confirmed saved content. After acceptance, the app checks the same capture's status while it is running and shows the final receipt, including a later selector failure. A queued or incomplete receipt keeps the capture request ID locally under an opaque selection key alongside a fingerprint of its originating capture credential. Saving different settings stops requests and receipts under the previous configuration. If status cannot be checked or the app is closed, choosing the same selection again with the same pairing resumes that capture, including after relaunch or an origin change. A different pairing keeps the earlier unfinished occurrence and explains the change. Restore its pairing to resume it, or choose **Add new capture** to deliberately create a separate request in the current library. Saving one occurrence only clears that occurrence's retained reference.

## Development qualification

On macOS, `bash tests/run_booru_capture_tests.sh` compiles the Foundation capture client and exercises both scopes against a generated loopback receiver. The fixture maps synthetic HTTPS names onto its local HTTP server; it verifies JSON, bearer header, exact selector, linked source, opaque request identity, fallback, cancellation and refusal behavior. The normal retained-capture entrance is also exercised with two synthetic pairings at one origin: the replacement pairing sends no old retry, an explicitly new capture gets a distinct ID, and restoring each pairing recovers its own occurrence. A separate native URLSession request to the loopback server tests the actual production redirect delegate, with an ordinary redirect-following session as its positive control. Device menu behavior, real Keychain access, real TLS, and the actual receiver are separate qualification boundaries.
