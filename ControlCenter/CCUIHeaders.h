#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@protocol CCUIContentModuleContentViewController <NSObject>
@required
- (CGFloat)preferredExpandedContentHeight;
@optional
- (CGFloat)preferredExpandedContentWidth;
- (BOOL)providesOwnPlatter;
- (BOOL)shouldBeginTransitionToExpandedContentModule;
- (void)willTransitionToExpandedContentMode:(BOOL)animated;
- (void)willReturnToExpandedContentModule;
@end
@interface CCUIMenuModuleItem : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *subtitle;
@property (nonatomic, assign, getter=isSelected) BOOL selected;
- (instancetype)initWithTitle:(NSString *)title identifier:(NSString *)identifier handler:(void (^)(void))handler;
- (void)setSubtitle:(nullable NSString *)subtitle;
- (void)setSelectedGlyphColor:(UIColor *)color;
@end
@interface CCUIMenuModuleViewController : UIViewController <CCUIContentModuleContentViewController>
@property (nonatomic, copy) NSArray<CCUIMenuModuleItem *> *menuItems;
@property (nonatomic, assign) NSInteger visibleMenuItems;
@property (nonatomic, assign) NSInteger minimumMenuItems;
@property (nonatomic, assign) BOOL useTallLayout;
@property (nonatomic, assign) NSUInteger indentation;
@property (nonatomic, weak, nullable) id contentModuleContext;
- (void)setUseIndentedLayout:(BOOL)useIndentedLayout;
- (void)buttonTapped:(nullable id)sender forEvent:(nullable id)event;
- (void)didTransitionToExpandedContentMode:(BOOL)animated;
- (void)willReturnToExpandedContentModule;
- (void)setGlyphImage:(UIImage *)image;
- (void)setSelectedGlyphColor:(UIColor *)color;
- (void)setSelected:(BOOL)selected;
- (void)setMenuItems:(NSArray<CCUIMenuModuleItem *> *)menuItems;
- (void)setUseTallLayout:(BOOL)useTallLayout;
- (NSArray<CCUIMenuModuleItem *> *)updatedMenuItems;
@end
@protocol CCUIContentModule <NSObject>
@required
@property (nonatomic, strong, readonly) UIViewController<CCUIContentModuleContentViewController> *contentViewController;
@optional
@property (nonatomic, strong, readonly, nullable) UIViewController *backgroundViewController;
@end
NS_ASSUME_NONNULL_END
