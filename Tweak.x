/**
 * GeoMask Pro Enabler
 * 
 * 绕过 GeoMask 订阅验证，解锁 Pro 功能
 * 
 * 基于逆向分析:
 * - SubscriptionManager: _TtC7GeoMask19SubscriptionManager
 * - SubscriptionDetails: _TtV7GeoMask19SubscriptionDetails  
 * - SubscriptionStatus 枚举: 0=inactive, 1=active, 2=expired
 * 
 * 产品 ID:
 * - com.futurelinkltd.GeoMask.monthly
 * - com.futurelinkltd.GeoMask.yearly
 * - com.futurelinkltd.GeoMask.lifetime
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <substrate.h>

// ============================================
// MARK: - 日志宏
// ============================================

#define TWEAK_NAME @"GeoMaskPro"
#define LOG(fmt, ...) NSLog(@"[%@] " fmt, TWEAK_NAME, ##__VA_ARGS__)

// ============================================
// MARK: - Swift 类名 (Name Mangling)
// ============================================

// Swift 类名格式: _TtC<模块长度><模块名><类长度><类名>
// GeoMask.SubscriptionManager -> _TtC7GeoMask19SubscriptionManager

#define kSubscriptionManagerClass "_TtC7GeoMask19SubscriptionManager"
#define kSubscriptionDetailsClass "_TtV7GeoMask19SubscriptionDetails"

// ============================================
// MARK: - SubscriptionStatus 枚举值
// ============================================

typedef NS_ENUM(NSInteger, SubscriptionStatus) {
    SubscriptionStatusInactive = 0,
    SubscriptionStatusActive = 1,
    SubscriptionStatusExpired = 2
};

// ============================================
// MARK: - Hook SubscriptionManager
// ============================================

%hook _TtC7GeoMask19SubscriptionManager

// Hook details getter - 返回伪造的已激活订阅详情
- (id)details {
    LOG(@"📦 [SubscriptionManager] details getter called");
    
    // 调用原始方法获取结构
    id original = %orig;
    
    // 尝试修改状态 (如果可以)
    if ([original respondsToSelector:@selector(setStatus:)]) {
        [original performSelector:@selector(setStatus:) withObject:@(SubscriptionStatusActive)];
        LOG(@"✅ Set status to Active");
    }
    
    return original;
}

// Hook isPurchasing getter - 总是返回 NO
- (BOOL)isPurchasing {
    LOG(@"💰 [SubscriptionManager] isPurchasing -> NO");
    return NO;
}

%end

// ============================================
// MARK: - Hook Published<SubscriptionDetails>
// ============================================

// 由于 Swift 使用 @Published 属性包装器，我们需要 hook 其 wrappedValue

%hook _TtGC7Combine9PublishedV7GeoMask19SubscriptionDetails

- (id)wrappedValue {
    LOG(@"📦 [Published<SubscriptionDetails>] wrappedValue called");
    id value = %orig;
    return value;
}

%end

// ============================================
// MARK: - 通用方法：Hook 任何返回订阅状态的方法
// ============================================

%hook NSObject

// 拦截可能的状态检查方法
- (id)valueForKey:(NSString *)key {
    id result = %orig;
    
    // 检查是否在访问订阅相关的 key
    if ([key isEqualToString:@"status"] || 
        [key isEqualToString:@"subscriptionStatus"] ||
        [key isEqualToString:@"isProOnly"]) {
        
        NSString *className = NSStringFromClass([self class]);
        if ([className containsString:@"Subscription"] || 
            [className containsString:@"GeoMask"]) {
            LOG(@"🔑 [%@] valueForKey:%@ -> forcing active", className, key);
            
            // 如果是状态相关的 key，返回 active 状态
            if ([key isEqualToString:@"status"]) {
                return @(SubscriptionStatusActive);
            }
            if ([key isEqualToString:@"isProOnly"]) {
                return @YES;
            }
        }
    }
    
    return result;
}

%end

// ============================================
// MARK: - Hook StoreKit 验证 (可选)
// ============================================

%hook SKPaymentQueue

// 拦截恢复购买请求
- (void)restoreCompletedTransactions {
    LOG(@"🛒 [SKPaymentQueue] restoreCompletedTransactions");
    %orig;
}

%end

// ============================================
// MARK: - 运行时方法替换
// ============================================

static void HookSubscriptionDetailsStatus(void) {
    // 查找 SubscriptionDetails 类（可能是结构体，通过类方法访问）
    Class detailsClass = objc_getClass(kSubscriptionDetailsClass);
    if (!detailsClass) {
        LOG(@"⚠️ SubscriptionDetails class not found, trying runtime search...");
        
        // 尝试遍历所有类查找
        unsigned int classCount;
        Class *classes = objc_copyClassList(&classCount);
        for (unsigned int i = 0; i < classCount; i++) {
            NSString *className = NSStringFromClass(classes[i]);
            if ([className containsString:@"Subscription"] && 
                [className containsString:@"GeoMask"]) {
                LOG(@"🔍 Found class: %@", className);
            }
        }
        free(classes);
        return;
    }
    
    LOG(@"✅ Found SubscriptionDetails class: %@", detailsClass);
}

// ============================================
// MARK: - 内存 Patch (备选方案)
// ============================================

#import <mach/mach.h>
#import <mach-o/dyld.h>

static void PatchSubscriptionCheck(void) {
    // 获取 GeoMask 模块基址
    const struct mach_header *header = NULL;
    intptr_t slide = 0;
    
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (strstr(name, "GeoMask") && !strstr(name, ".dylib")) {
            header = _dyld_get_image_header(i);
            slide = _dyld_get_image_vmaddr_slide(i);
            LOG(@"🎯 Found GeoMask at slide: 0x%lx", slide);
            break;
        }
    }
    
    if (!header) {
        LOG(@"❌ GeoMask binary not found");
        return;
    }
    
    // 关键验证函数偏移 (从 IDA 分析得到)
    // 状态检查: 0x1000D54AC - 0x100000000 = 0xD54AC
    // 条件跳转: 0x1000D54B0 - 0x100000000 = 0xD54B0
    
    uintptr_t baseAddr = (uintptr_t)header;
    uintptr_t patchAddr1 = baseAddr + 0xD54B0;  // 条件跳转位置
    uintptr_t patchAddr2 = baseAddr + 0xD559C;  // 日期检查位置
    
    LOG(@"📍 Patch address 1: 0x%lx", patchAddr1);
    LOG(@"📍 Patch address 2: 0x%lx", patchAddr2);
    
    // 注意: 直接内存 patch 需要更改内存保护
    // 这里只是示例，实际需要使用 vm_protect
    
    /*
    // NOP patch (ARM64: 0x1F2003D5)
    uint32_t nop = 0xD503201F;
    
    kern_return_t kr;
    kr = vm_protect(mach_task_self(), patchAddr1 & ~0xFFF, 0x1000, 
                    FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_EXECUTE);
    if (kr == KERN_SUCCESS) {
        *(uint32_t *)patchAddr1 = nop;
        LOG(@"✅ Patched address 1");
    }
    */
}

// ============================================
// MARK: - 构造函数
// ============================================

%ctor {
    @autoreleasepool {
        LOG(@"🚀 GeoMask Pro Enabler loaded!");
        LOG(@"📱 Bundle: %@", [[NSBundle mainBundle] bundleIdentifier]);
        
        // 只在 GeoMask 应用中激活
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
        if (![bundleID isEqualToString:@"com.futurelinkltd.GeoMask"]) {
            LOG(@"⏭️ Not GeoMask, skipping...");
            return;
        }
        
        LOG(@"✅ Initializing hooks for GeoMask...");
        
        // 运行时搜索相关类
        HookSubscriptionDetailsStatus();
        
        // 可选: 内存 patch
        // PatchSubscriptionCheck();
        
        LOG(@"🎉 GeoMask Pro Enabler initialized!");
    }
}


