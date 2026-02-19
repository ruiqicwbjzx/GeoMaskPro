/**
 * SK2Patcher.m - StoreKit 2 内存补丁工具实现
 */

#import "SK2Patcher.h"

#define LOG(fmt, ...) NSLog(@"[SK2Patcher] " fmt, ##__VA_ARGS__)

// ============================================
// MARK: - 获取模块基址
// ============================================

uintptr_t SK2GetModuleBase(const char *moduleName) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *imageName = _dyld_get_image_name(i);
        if (imageName && strstr(imageName, moduleName)) {
            // 确保是主程序而不是 dylib
            if (strstr(imageName, ".app/")) {
                uintptr_t base = (uintptr_t)_dyld_get_image_header(i);
                LOG(@"Found %s at base: 0x%lx", moduleName, base);
                return base;
            }
        }
    }
    LOG(@"Module %s not found", moduleName);
    return 0;
}

// ============================================
// MARK: - 内存补丁核心函数
// ============================================

BOOL SK2PatchMemory(uintptr_t address, const void *data, size_t size) {
    // 计算页面对齐的地址
    uintptr_t pageStart = address & ~(PAGE_SIZE - 1);
    size_t pageOffset = address - pageStart;
    size_t totalSize = pageOffset + size;
    
    // 计算需要的页面数
    size_t pageCount = (totalSize + PAGE_SIZE - 1) / PAGE_SIZE;
    size_t regionSize = pageCount * PAGE_SIZE;
    
    kern_return_t kr;
    
    // Step 1: 修改内存保护为可写
    kr = vm_protect(mach_task_self(),
                    pageStart,
                    regionSize,
                    FALSE,
                    VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    
    if (kr != KERN_SUCCESS) {
        LOG(@"❌ vm_protect (RW) failed at 0x%lx: %s", address, mach_error_string(kr));
        return NO;
    }
    
    // Step 2: 写入补丁数据
    memcpy((void *)address, data, size);
    
    // Step 3: 恢复执行权限
    kr = vm_protect(mach_task_self(),
                    pageStart,
                    regionSize,
                    FALSE,
                    VM_PROT_READ | VM_PROT_EXECUTE);
    
    if (kr != KERN_SUCCESS) {
        LOG(@"⚠️ vm_protect (RX) failed at 0x%lx: %s", address, mach_error_string(kr));
        // 不返回失败，因为写入可能已成功
    }
    
    // Step 4: 刷新指令缓存 (ARM 架构必须)
    sys_icache_invalidate((void *)address, size);
    
    LOG(@"✅ Patched %zu bytes at 0x%lx", size, address);
    return YES;
}

// ============================================
// MARK: - 读取指令
// ============================================

uint32_t SK2ReadInstruction(uintptr_t address) {
    return *(uint32_t *)address;
}

// ============================================
// MARK: - 应用单个补丁
// ============================================

BOOL SK2ApplyPatch(uintptr_t baseAddress, SK2PatchInfo *patch) {
    uintptr_t targetAddr = baseAddress + patch->offset;
    uint32_t currentInst = SK2ReadInstruction(targetAddr);
    
    // 验证原始指令
    if (patch->original != 0 && currentInst != patch->original) {
        LOG(@"⚠️ [%s] Instruction mismatch at 0x%lx", patch->description, targetAddr);
        LOG(@"   Expected: 0x%08X, Found: 0x%08X", patch->original, currentInst);
        
        if (patch->required) {
            return NO;
        }
        // 非必须的补丁可以继续尝试
    } else {
        LOG(@"✓ [%s] Found at 0x%lx: 0x%08X", patch->description, targetAddr, currentInst);
    }
    
    // 应用补丁
    return SK2PatchMemory(targetAddr, &patch->patched, sizeof(uint32_t));
}

// ============================================
// MARK: - 批量应用补丁
// ============================================

int SK2ApplyPatches(uintptr_t baseAddress, SK2PatchInfo *patches, int count) {
    int successCount = 0;
    
    LOG(@"Applying %d patches to base 0x%lx", count, baseAddress);
    
    for (int i = 0; i < count; i++) {
        if (SK2ApplyPatch(baseAddress, &patches[i])) {
            successCount++;
        } else if (patches[i].required) {
            LOG(@"❌ Required patch failed: %s", patches[i].description);
        }
    }
    
    LOG(@"Applied %d/%d patches successfully", successCount, count);
    return successCount;
}

// ============================================
// MARK: - 调试：反汇编指令
// ============================================

void SK2DisassembleInstruction(uintptr_t address, uint32_t inst) {
    // 简单的 ARM64 指令识别
    
    if (inst == ARM64_NOP) {
        LOG(@"0x%lx: NOP", address);
        return;
    }
    
    if (inst == ARM64_RET) {
        LOG(@"0x%lx: RET", address);
        return;
    }
    
    // B.cond 条件跳转 (0x54xxxxxx)
    if ((inst & 0xFF000010) == 0x54000000) {
        int cond = inst & 0xF;
        int offset = ((inst >> 5) & 0x7FFFF) << 2;
        if (offset & 0x80000) offset |= 0xFFF00000;  // 符号扩展
        
        const char *condNames[] = {
            "EQ", "NE", "CS", "CC", "MI", "PL", "VS", "VC",
            "HI", "LS", "GE", "LT", "GT", "LE", "AL", "NV"
        };
        LOG(@"0x%lx: B.%s 0x%lx", address, condNames[cond], address + offset);
        return;
    }
    
    // B 无条件跳转 (0x14xxxxxx)
    if ((inst & 0xFC000000) == 0x14000000) {
        int offset = (inst & 0x3FFFFFF) << 2;
        if (offset & 0x8000000) offset |= 0xF0000000;
        LOG(@"0x%lx: B 0x%lx", address, address + offset);
        return;
    }
    
    // CBZ/CBNZ (0x34/0x35)
    if ((inst & 0x7E000000) == 0x34000000) {
        int isNZ = (inst >> 24) & 1;
        int reg = inst & 0x1F;
        int offset = ((inst >> 5) & 0x7FFFF) << 2;
        LOG(@"0x%lx: CB%sZ W%d, +0x%x", address, isNZ ? "N" : "", reg, offset);
        return;
    }
    
    // TBZ/TBNZ (0x36/0x37)
    if ((inst & 0x7E000000) == 0x36000000) {
        int isNZ = (inst >> 24) & 1;
        int bit = ((inst >> 19) & 0x1F) | ((inst >> 26) & 0x20);
        int offset = ((inst >> 5) & 0x3FFF) << 2;
        LOG(@"0x%lx: TB%sZ bit%d, +0x%x", address, isNZ ? "N" : "", bit, offset);
        return;
    }
    
    // CMP (部分)
    if ((inst & 0x7FE0001F) == 0x6B00001F) {
        int rn = (inst >> 5) & 0x1F;
        int rm = (inst >> 16) & 0x1F;
        LOG(@"0x%lx: CMP W%d, W%d", address, rn, rm);
        return;
    }
    
    // 未知指令
    LOG(@"0x%lx: 0x%08X (unknown)", address, inst);
}


