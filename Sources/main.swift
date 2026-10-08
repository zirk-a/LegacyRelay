import Foundation
#if !LEGACYRELAY_WEBKIT_ONLY
import GeckoView

LegacyRelayGeckoProfile.prepareBeforeGeckoStarts(
    defaultProfileIdentifier: RelayProvider.initialGeckoProviderIdentifier
)
GeckoRuntime.main(argc: CommandLine.argc, argv: CommandLine.unsafeArgv)
#else
import UIKit
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
#endif
