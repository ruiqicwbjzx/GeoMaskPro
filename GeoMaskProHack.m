/**
 * GeoMask Pro Enabler - dylib_dobby_hook 版本
 * 
 * 基于 https://github.com/marlkiller/dylib_dobby_hook 框架
 * 
 * 极简补丁策略 - 只补丁 2 个核心状态控制点
 * 状态值: 0=inactive, 1=active, 2=expired
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <mach/vm_map.h>
#import <libkern/OSCacheControl.h>
#import "HackProtocolDefault.h"
#import "Constant.h"
#import "dobby.h"

#define LOG(fmt, ...) NSLog(@"[GeoMask] " fmt, ##__VA_ARGS__)

// ═══════════════════════════════════════════════════════════════
#pragma mark - 补丁定义
// ═══════════════════════════════════════════════════════════════

typedef struct {
    uintptr_t offset;
    uint8_t original[4];
    uint8_t patched[4];
    const char *desc;
} PatchEntry;

static PatchEntry g_patches[] = {
    {
        // 补丁 1: 强制状态计算 = 1 (active)
        // CSINC W25, W25, W8, NE → MOV W25, #1
        .offset = 0xEFB8C,
        .original = {0x39, 0x13, 0x88, 0x1A},
        .patched  = {0x39, 0x00, 0x80, 0x52},
        .desc = "Force status calc = 1"
    },
    {
        // 补丁 2: 强制状态写入 = 1 (active)
        // LDR W8, [SP, #0x24] → MOV W8, #1
        .offset = 0xEFE40,
        .original = {0xE8, 0x27, 0x40, 0xB9},
        .patched  = {0x28, 0x00, 0x80, 0x52},
        .desc = "Force status write = 1"
    },
};

#define PATCH_COUNT (sizeof(g_patches) / sizeof(g_patches[0]))

// ═══════════════════════════════════════════════════════════════
#pragma mark - NSUserDefaults Hook 原始实现
// ═══════════════════════════════════════════════════════════════

static IMP orig_objectForKey;
static IMP orig_integerForKey;
static IMP orig_boolForKey;

static id hooked_objectForKey(id self, SEL _cmd, NSString *key) {
    if ([key isEqualToString:@"appSubscriptionDetails"]) {
        NSDictionary *fake = @{
            @"status": @1,
            @"productId": @"com.futurelinkltd.GeoMask.lifetime",
            @"isLifetime": @YES,
            @"expirationDate": @"2099-12-31T23:59:59Z"
        };
        NSData *data = [NSJSONSerialization dataWithJSONObject:fake options:0 error:nil];
        return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    }
    return ((id (*)(id, SEL, NSString *))orig_objectForKey)(self, _cmd, key);
}

static NSInteger hooked_integerForKey(id self, SEL _cmd, NSString *key) {
    if ([key containsString:@"subscriptionStatus"] || [key containsString:@"SubscriptionStatus"]) {
        return 1;
    }
    return ((NSInteger (*)(id, SEL, NSString *))orig_integerForKey)(self, _cmd, key);
}

static BOOL hooked_boolForKey(id self, SEL _cmd, NSString *key) {
    if ([key isEqualToString:@"isPro"] || 
        [key isEqualToString:@"isProUser"] || 
        [key isEqualToString:@"isLifetime"]) {
        return YES;
    }
    return ((BOOL (*)(id, SEL, NSString *))orig_boolForKey)(self, _cmd, key);
}

// ═══════════════════════════════════════════════════════════════
#pragma mark - GeoMaskProHack 实现
// ═══════════════════════════════════════════════════════════════

@interface GeoMaskProHack : HackProtocolDefault
@end

@implementation GeoMaskProHack

- (NSString *)getAppName {
    return @"com.futurelinkltd.GeoMask";
}

- (NSString *)getSupportAppVersion {
    return @"*";  // 支持所有版本，实际补丁会校验字节
}

- (BOOL)hack {
    LOG(@"╔═══════════════════════════════════════════════════════╗");
    LOG(@"║     GeoMask Pro - dylib_dobby_hook                    ║");
    LOG(@"╚═══════════════════════════════════════════════════════╝");
    
#if defined(__arm64__) || defined(__aarch64__)
    [self applyBinaryPatches];
    [self hookNSUserDefaults];
#else
    LOG(@"⚠️ Only ARM64 is supported");
#endif
    
    return YES;
}

// ═══════════════════════════════════════════════════════════════
#pragma mark - 二进制补丁
// ═══════════════════════════════════════════════════════════════

- (uintptr_t)getBaseAddress {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *imagePath = _dyld_get_image_name(i);
        if (imagePath && strstr(imagePath, "GeoMask") && strstr(imagePath, ".app/")) {
            return (uintptr_t)_dyld_get_image_header(i);
        }
    }
    return 0;
}

- (BOOL)patchMemoryAt:(uintptr_t)address data:(const void *)data size:(size_t)size {
    uintptr_t pageStart = address & ~(PAGE_SIZE - 1);
    
    kern_return_t kr = vm_protect(mach_task_self(), pageStart, PAGE_SIZE, FALSE,
                                   VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        LOG(@"❌ vm_protect failed: %s", mach_error_string(kr));
        return NO;
    }
    
    memcpy((void *)address, data, size);
    
    vm_protect(mach_task_self(), pageStart, PAGE_SIZE, FALSE,
               VM_PROT_READ | VM_PROT_EXECUTE);
    
    sys_icache_invalidate((void *)address, size);
    return YES;
}

- (void)applyBinaryPatches {
    uintptr_t base = [self getBaseAddress];
    if (!base) {
        LOG(@"❌ Cannot find base address");
        return;
    }
    
    LOG(@"📍 Base: 0x%lx", base);
    
    int success = 0;
    for (int i = 0; i < PATCH_COUNT; i++) {
        PatchEntry *p = &g_patches[i];
        uintptr_t addr = base + p->offset;
        uint8_t *current = (uint8_t *)addr;
        
        if (memcmp(current, p->original, 4) == 0) {
            if ([self patchMemoryAt:addr data:p->patched size:4]) {
                LOG(@"✅ %s @ 0x%lX", p->desc, p->offset);
                success++;
            }
        } else {
            LOG(@"⚠️ %s - bytes mismatch", p->desc);
        }
    }
    
    LOG(@"📊 Patches: %d/%d", success, (int)PATCH_COUNT);
}

// ═══════════════════════════════════════════════════════════════
#pragma mark - ObjC Method Hook
// ═══════════════════════════════════════════════════════════════

- (void)hookNSUserDefaults {
    Class cls = [NSUserDefaults class];
    
    // Hook objectForKey:
    Method m1 = class_getInstanceMethod(cls, @selector(objectForKey:));
    orig_objectForKey = method_setImplementation(m1, (IMP)hooked_objectForKey);
    LOG(@"✅ Hooked -[NSUserDefaults objectForKey:]");
    
    // Hook integerForKey:
    Method m2 = class_getInstanceMethod(cls, @selector(integerForKey:));
    orig_integerForKey = method_setImplementation(m2, (IMP)hooked_integerForKey);
    LOG(@"✅ Hooked -[NSUserDefaults integerForKey:]");
    
    // Hook boolForKey:
    Method m3 = class_getInstanceMethod(cls, @selector(boolForKey:));
    orig_boolForKey = method_setImplementation(m3, (IMP)hooked_boolForKey);
    LOG(@"✅ Hooked -[NSUserDefaults boolForKey:]");
}

@end

