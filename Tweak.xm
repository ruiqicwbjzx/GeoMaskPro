/**
 * GeoMask Pro Enabler v5.1 - 方案 B+ 极简版
 * 
 * ═══════════════════════════════════════════════════════════════
 * 极简补丁策略 - 只补丁 2 个核心状态控制点
 * ═══════════════════════════════════════════════════════════════
 * 
 * 【核心原理】
 * 
 * 订阅状态只有 3 种: 0=inactive, 1=active, 2=expired
 * 
 * 我们只需要在两个地方强制把状态设为 1:
 * 
 * 1. 0xEFB8C - 状态计算点 (CSINC → MOV W25, #1)
 *    阻止状态被计算为 2 (expired)
 * 
 * 2. 0xEFE40 - 状态写入点 (LDR → MOV W8, #1)
 *    确保写入的状态永远是 1 (active)
 * 
 * 理论上，只要状态始终是 1，UI 层自然会显示 "已订阅"
 * 
 * ═══════════════════════════════════════════════════════════════
 */

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <mach/vm_map.h>
#import <libkern/OSCacheControl.h>
#import <substrate.h>

#define LOG(fmt, ...) NSLog(@"[GeoMask5] " fmt, ##__VA_ARGS__)

// ═══════════════════════════════════════════════════════════════
// MARK: - 全局变量
// ═══════════════════════════════════════════════════════════════

static uintptr_t g_baseAddress = 0;
static BOOL g_patched = NO;

// ═══════════════════════════════════════════════════════════════
// MARK: - 补丁信息结构
// ═══════════════════════════════════════════════════════════════

typedef struct {
    uintptr_t offset;       // 相对偏移
    uint8_t original[4];    // 原始字节 (小端序)
    uint8_t patched[4];     // 补丁字节
    const char *desc;       // 描述
} PatchEntry;

// ═══════════════════════════════════════════════════════════════
// MARK: - 方案 B+: 极简补丁 (只需 2 个核心点!)
// ═══════════════════════════════════════════════════════════════

static PatchEntry g_patches[] = {
    
    // ═══════════════════════════════════════════════════════════
    // 【核心】只补丁状态控制点，让状态永远是 1 (active)
    // ═══════════════════════════════════════════════════════════
    
    {
        // ⭐ 补丁 1: 强制状态计算结果为 1 (active)
        // 在 sub_1000EF4F0 中，CSINC 会根据条件把状态设为 2 (expired)
        // 改成 MOV W25, #1 强制永远是 active
        .offset = 0xEFB8C,
        .original = {0x39, 0x13, 0x88, 0x1A},  // CSINC W25, W25, W8, NE
        .patched  = {0x39, 0x00, 0x80, 0x52},  // MOV W25, #1
        .desc = "CORE: Force status calc = 1"
    },
    
    {
        // ⭐ 补丁 2: 强制状态写入为 1 (active)  
        // 在 sub_1000EFD64 中，这里读取栈上的状态值并写入
        // 改成直接 MOV W8, #1 确保写入的永远是 active
        .offset = 0xEFE40,
        .original = {0xE8, 0x27, 0x40, 0xB9},  // LDR W8, [SP, #0x24]
        .patched  = {0x28, 0x00, 0x80, 0x52},  // MOV W8, #1
        .desc = "CORE: Force status write = 1"
    },
};

#define PATCH_COUNT (sizeof(g_patches) / sizeof(g_patches[0]))

// ═══════════════════════════════════════════════════════════════
// MARK: - 工具函数
// ═══════════════════════════════════════════════════════════════

static uintptr_t GetAppBaseAddress(const char *appName) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *imagePath = _dyld_get_image_name(i);
        if (imagePath && strstr(imagePath, appName) && strstr(imagePath, ".app/")) {
            return (uintptr_t)_dyld_get_image_header(i);
        }
    }
    return 0;
}

static BOOL PatchMemoryAt(uintptr_t address, const void *data, size_t size) {
    uintptr_t pageStart = address & ~(PAGE_SIZE - 1);
    
    kern_return_t kr = vm_protect(
        mach_task_self(),
        pageStart,
        PAGE_SIZE,
        FALSE,
        VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY
    );
    
    if (kr != KERN_SUCCESS) {
        LOG(@"❌ vm_protect failed: %s", mach_error_string(kr));
        return NO;
    }
    
    memcpy((void *)address, data, size);
    
    vm_protect(
        mach_task_self(),
        pageStart,
        PAGE_SIZE,
        FALSE,
        VM_PROT_READ | VM_PROT_EXECUTE
    );
    
    sys_icache_invalidate((void *)address, size);
    
    return YES;
}

// ═══════════════════════════════════════════════════════════════
// MARK: - 应用补丁
// ═══════════════════════════════════════════════════════════════

static void ApplyAllPatches(void) {
    if (g_patched) return;
    
    g_baseAddress = GetAppBaseAddress("GeoMask");
    if (!g_baseAddress) {
        LOG(@"❌ Cannot find GeoMask base address");
        return;
    }
    
    LOG(@"═══════════════════════════════════════════════════════");
    LOG(@"📍 Base: 0x%lx | Patches: %d", g_baseAddress, (int)PATCH_COUNT);
    LOG(@"═══════════════════════════════════════════════════════");
    
    int success = 0;
    
    for (int i = 0; i < PATCH_COUNT; i++) {
        PatchEntry *p = &g_patches[i];
        uintptr_t addr = g_baseAddress + p->offset;
        uint8_t *current = (uint8_t *)addr;
        
        if (memcmp(current, p->original, 4) == 0) {
            if (PatchMemoryAt(addr, p->patched, 4)) {
                LOG(@"✅ [%d] %s", i + 1, p->desc);
                success++;
            } else {
                LOG(@"❌ [%d] %s - WRITE FAILED", i + 1, p->desc);
            }
        } else {
            LOG(@"⚠️ [%d] %s - MISMATCH", i + 1, p->desc);
            LOG(@"   Expected: %02X%02X%02X%02X, Found: %02X%02X%02X%02X",
                p->original[0], p->original[1], p->original[2], p->original[3],
                current[0], current[1], current[2], current[3]);
        }
    }
    
    LOG(@"═══════════════════════════════════════════════════════");
    LOG(@"📊 Result: %d/%d patches applied", success, (int)PATCH_COUNT);
    LOG(@"═══════════════════════════════════════════════════════");
    
    g_patched = YES;
}

// ═══════════════════════════════════════════════════════════════
// MARK: - NSUserDefaults Hook (简化版)
// ═══════════════════════════════════════════════════════════════

%hook NSUserDefaults

- (id)objectForKey:(NSString *)key {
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
    return %orig;
}

- (NSInteger)integerForKey:(NSString *)key {
    if ([key containsString:@"subscriptionStatus"] || [key containsString:@"SubscriptionStatus"]) {
        return 1;  // active
    }
    return %orig;
}

- (BOOL)boolForKey:(NSString *)key {
    if ([key isEqualToString:@"isPro"] || [key isEqualToString:@"isProUser"] || [key isEqualToString:@"isLifetime"]) {
        return YES;
    }
    return %orig;
}

%end

// ═══════════════════════════════════════════════════════════════
// MARK: - 构造函数
// ═══════════════════════════════════════════════════════════════

%ctor {
    @autoreleasepool {
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
        
        if (![bundleID isEqualToString:@"com.futurelinkltd.GeoMask"]) {
            return;
        }
        
        LOG(@"");
        LOG(@"╔═══════════════════════════════════════════════════════╗");
        LOG(@"║     GeoMask Pro v5.1 - Ultra Minimal                  ║");
        LOG(@"║     方案 B+: 只需 2 个核心补丁点                       ║");
        LOG(@"╚═══════════════════════════════════════════════════════╝");
        LOG(@"");
        
        // 立即应用补丁
        ApplyAllPatches();
        
        // 延迟再次检查 (处理延迟加载)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!g_patched) {
                LOG(@"⏰ Delayed patch...");
                ApplyAllPatches();
            }
        });
        
        LOG(@"🎉 GeoMask Pro v5.0 initialized!");
        LOG(@"");
    }
}
