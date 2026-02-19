/**
 * SK2Patcher.h - StoreKit 2 内存补丁工具
 * 
 * 用于绕过 Swift async/await 实现的 StoreKit 2 验证
 */

#ifndef SK2Patcher_h
#define SK2Patcher_h

#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <mach/vm_map.h>
#import <libkern/OSCacheControl.h>

// ============================================
// MARK: - ARM64 指令定义
// ============================================

// NOP 指令 (空操作)
#define ARM64_NOP           0xD503201F

// 无条件跳转 (B)
#define ARM64_B(offset)     (0x14000000 | ((offset >> 2) & 0x3FFFFFF))

// MOV W0, #1 (返回 true)
#define ARM64_MOV_W0_1      0x52800020

// MOV W0, #0 (返回 false)  
#define ARM64_MOV_W0_0      0x52800000

// RET (返回)
#define ARM64_RET           0xD65F03C0

// ============================================
// MARK: - Patch 信息结构
// ============================================

typedef struct {
    uintptr_t offset;           // 相对于模块基址的偏移
    uint32_t original;          // 原始指令 (用于验证)
    uint32_t patched;           // 补丁指令
    const char *description;    // 描述
    BOOL required;              // 是否必须成功
} SK2PatchInfo;

// ============================================
// MARK: - API 声明
// ============================================

/**
 * 获取指定模块的基址
 * @param moduleName 模块名称（如 "GeoMask"）
 * @return 基址，失败返回 0
 */
uintptr_t SK2GetModuleBase(const char *moduleName);

/**
 * 修改内存保护并写入数据
 * @param address 目标地址
 * @param data 要写入的数据
 * @param size 数据大小
 * @return 是否成功
 */
BOOL SK2PatchMemory(uintptr_t address, const void *data, size_t size);

/**
 * 应用单个补丁
 * @param baseAddress 模块基址
 * @param patch 补丁信息
 * @return 是否成功
 */
BOOL SK2ApplyPatch(uintptr_t baseAddress, SK2PatchInfo *patch);

/**
 * 批量应用补丁
 * @param baseAddress 模块基址
 * @param patches 补丁数组
 * @param count 补丁数量
 * @return 成功的补丁数量
 */
int SK2ApplyPatches(uintptr_t baseAddress, SK2PatchInfo *patches, int count);

/**
 * 读取指定地址的指令
 * @param address 目标地址
 * @return 指令值
 */
uint32_t SK2ReadInstruction(uintptr_t address);

/**
 * 反汇编指令（用于调试）
 * @param address 地址
 * @param instruction 指令值
 */
void SK2DisassembleInstruction(uintptr_t address, uint32_t instruction);

#endif /* SK2Patcher_h */


