# Local Network Scanner

SwiftUI iPadOS app that probes the local `/24` subnet, checks a small set of common TCP ports, and shows any responsive hosts in a list.

## Notes

- Add this source into an Xcode iPad app target.
- Keep `NSLocalNetworkUsageDescription` in the app `Info.plist`.
- The app uses TCP connection attempts rather than raw ICMP, which fits iPadOS constraints better.
