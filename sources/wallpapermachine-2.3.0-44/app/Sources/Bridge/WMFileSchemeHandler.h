#pragma once
#import <WebKit/WebKit.h>

// Same bounded reader for in-app previews and home/lock WebKit surfaces.
@interface WMFileSchemeHandler : NSObject <WKURLSchemeHandler>
@property (nonatomic, copy, nonnull) NSString *baseDir;
@end
