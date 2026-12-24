#include "CSCSITaskBridge.h"

#include <stdlib.h>
#include <string.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/scsi/SCSITaskLib.h>

struct dd_scsi_handle {
    io_service_t service;
    IOCFPlugInInterface **plugIn;
    MMCDeviceInterface **mmc;
    SCSITaskDeviceInterface **taskDev;
    bool hasExclusive;
};

static void copy_trimmed_ascii(const uint8_t *src, size_t src_len, char *dst, size_t dst_len) {
    if (!dst || dst_len == 0) return;
    size_t n = src_len < dst_len - 1 ? src_len : dst_len - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
    while (n > 0 && (dst[n - 1] == ' ' || dst[n - 1] == '\0')) {
        dst[--n] = '\0';
    }
}

static void copy_cfstring_prop(CFDictionaryRef dict, CFStringRef key, char *dst, size_t dst_len) {
    if (!dict || !dst || dst_len == 0) return;
    dst[0] = '\0';
    CFTypeRef val = CFDictionaryGetValue(dict, key);
    if (val && CFGetTypeID(val) == CFStringGetTypeID()) {
        if (!CFStringGetCString((CFStringRef)val, dst, (CFIndex)dst_len, kCFStringEncodingUTF8)) {
            dst[0] = '\0';
        }
        dst[dst_len - 1] = '\0';
    }
}

static io_iterator_t create_authoring_iterator(void) {
    CFMutableDictionaryRef matching = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks
    );
    if (!matching) return IO_OBJECT_NULL;
    CFMutableDictionaryRef sub = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks
    );
    if (!sub) {
        CFRelease(matching);
        return IO_OBJECT_NULL;
    }
    CFDictionarySetValue(sub, CFSTR(kIOPropertySCSITaskDeviceCategory), CFSTR(kIOPropertySCSITaskAuthoringDevice));
    CFDictionarySetValue(matching, CFSTR(kIOPropertyMatchKey), sub);
    CFRelease(sub);

    io_iterator_t iter = IO_OBJECT_NULL;
    kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter);
    if (kr != KERN_SUCCESS) return IO_OBJECT_NULL;
    return iter;
}

static int32_t read_int32_prop(io_registry_entry_t entry, CFStringRef key, bool *found) {
    if (found) *found = false;
    CFTypeRef val = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
    if (!val) return 0;
    int32_t out = 0;
    if (CFGetTypeID(val) == CFNumberGetTypeID()) {
        if (CFNumberGetValue((CFNumberRef)val, kCFNumberSInt32Type, &out) && found) {
            *found = true;
        }
    }
    CFRelease(val);
    return out;
}

/// Walks ancestors in `kIOServicePlane` using the exact same priority order as `HardwareScanner.Registry.opticalDriveID`:
/// 1) `IOSCSIPeripheralDeviceNub` with `Peripheral Device Type == 5`
/// 2) `IOSCSIPeripheralDeviceType05` / `IOUserSCSIPeripheralDeviceType05`
/// 3) `IOCDBlockStorageDevice`
/// Fallback: `svc`'s own registry entry ID.
static uint64_t find_optical_drive_registry_id(io_service_t svc) {
    uint64_t self_id = 0;
    IORegistryEntryGetRegistryEntryID(svc, &self_id);

    uint64_t nub_id = 0;
    uint64_t type05_id = 0;
    uint64_t block_dev_id = 0;

    io_registry_entry_t cur = svc;
    while (cur != IO_OBJECT_NULL) {
        uint64_t cur_id = 0;
        if (IORegistryEntryGetRegistryEntryID(cur, &cur_id) == KERN_SUCCESS) {
            if (nub_id == 0 && IOObjectConformsTo(cur, "IOSCSIPeripheralDeviceNub")) {
                bool found = false;
                int32_t pdt = read_int32_prop(cur, CFSTR("Peripheral Device Type"), &found);
                if (found && pdt == 5) {
                    nub_id = cur_id;
                }
            }
            if (type05_id == 0 &&
                (IOObjectConformsTo(cur, "IOSCSIPeripheralDeviceType05") ||
                 IOObjectConformsTo(cur, "IOUserSCSIPeripheralDeviceType05"))) {
                type05_id = cur_id;
            }
            if (block_dev_id == 0 && IOObjectConformsTo(cur, "IOCDBlockStorageDevice")) {
                block_dev_id = cur_id;
            }
        }
        io_registry_entry_t parent = IO_OBJECT_NULL;
        kern_return_t kr = IORegistryEntryGetParentEntry(cur, kIOServicePlane, &parent);
        if (cur != svc) {
            IOObjectRelease(cur);
        }
        if (kr != KERN_SUCCESS) {
            break;
        }
        cur = parent;
    }

    if (nub_id != 0) return nub_id;
    if (type05_id != 0) return type05_id;
    if (block_dev_id != 0) return block_dev_id;
    return self_id;
}

int dd_scsi_list_drives(dd_scsi_drive_info_t *out_drives, int max_drives) {
    if (!out_drives || max_drives <= 0) return 0;
    io_iterator_t iter = create_authoring_iterator();
    if (iter == IO_OBJECT_NULL) return 0;

    int count = 0;
    io_service_t svc;
    while (count < max_drives && (svc = IOIteratorNext(iter)) != IO_OBJECT_NULL) {
        dd_scsi_drive_info_t info;
        memset(&info, 0, sizeof(info));
        IORegistryEntryGetRegistryEntryID(svc, &info.registry_entry_id);
        info.optical_drive_registry_id = find_optical_drive_registry_id(svc);

        io_name_t cls;
        if (IOObjectGetClass(svc, cls) == KERN_SUCCESS) {
            snprintf(info.io_class, sizeof(info.io_class), "%s", cls);
        }

        // Read Device Characteristics from self or parent IOSCSIPeripheralDeviceType05
        CFTypeRef devChars = IORegistryEntrySearchCFProperty(
            svc, kIOServicePlane, CFSTR("Device Characteristics"),
            kCFAllocatorDefault, kIORegistryIterateRecursively | kIORegistryIterateParents
        );
        if (devChars && CFGetTypeID(devChars) == CFDictionaryGetTypeID()) {
            CFDictionaryRef d = (CFDictionaryRef)devChars;
            copy_cfstring_prop(d, CFSTR("Vendor Name"), info.vendor, sizeof(info.vendor));
            copy_cfstring_prop(d, CFSTR("Product Name"), info.product, sizeof(info.product));
            copy_cfstring_prop(d, CFSTR("Product Revision Level"), info.revision, sizeof(info.revision));
        }
        if (devChars) CFRelease(devChars);

        out_drives[count++] = info;
        IOObjectRelease(svc);
    }
    IOObjectRelease(iter);
    return count;
}

int dd_scsi_open(uint64_t registry_entry_id, dd_scsi_handle_t **out_handle, int32_t *out_ior) {
    if (!out_handle) return -1;
    *out_handle = NULL;
    if (out_ior) *out_ior = kIOReturnError;

    CFMutableDictionaryRef matching = IORegistryEntryIDMatching(registry_entry_id);
    if (!matching) return -1;
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, matching);
    if (svc == IO_OBJECT_NULL) {
        if (out_ior) *out_ior = kIOReturnNoDevice;
        return -1;
    }

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    IOReturn kr = IOCreatePlugInInterfaceForService(svc, kIOMMCDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plugIn, &score);
    if (kr != KERN_SUCCESS || !plugIn) {
        if (out_ior) *out_ior = kr;
        IOObjectRelease(svc);
        return -1;
    }

    MMCDeviceInterface **mmc = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(plugIn, CFUUIDGetUUIDBytes(kIOMMCDeviceInterfaceID), (LPVOID *)&mmc);
    if (hr != S_OK || !mmc) {
        if (out_ior) *out_ior = (int32_t)hr;
        IODestroyPlugInInterface(plugIn);
        IOObjectRelease(svc);
        return -1;
    }

    SCSITaskDeviceInterface **taskDev = (*mmc)->GetSCSITaskDeviceInterface(mmc);
    if (!taskDev) {
        if (out_ior) *out_ior = kIOReturnNoDevice;
        (*mmc)->Release(mmc);
        IODestroyPlugInInterface(plugIn);
        IOObjectRelease(svc);
        return -1;
    }

    dd_scsi_handle_t *h = (dd_scsi_handle_t *)calloc(1, sizeof(dd_scsi_handle_t));
    if (!h) {
        (*taskDev)->Release(taskDev);
        (*mmc)->Release(mmc);
        IODestroyPlugInInterface(plugIn);
        IOObjectRelease(svc);
        if (out_ior) *out_ior = kIOReturnNoMemory;
        return -1;
    }
    h->service = svc;
    h->plugIn = plugIn;
    h->mmc = mmc;
    h->taskDev = taskDev;
    h->hasExclusive = false;
    *out_handle = h;
    if (out_ior) *out_ior = kIOReturnSuccess;
    return 0;
}

int dd_scsi_inquiry(
    dd_scsi_handle_t *handle,
    char *out_vendor, size_t vendor_len,
    char *out_product, size_t product_len,
    char *out_revision, size_t revision_len,
    int32_t *out_ior
) {
    if (!handle || !handle->mmc) return -1;
    SCSICmd_INQUIRY_StandardData inq;
    memset(&inq, 0, sizeof(inq));
    SCSI_Sense_Data sense;
    memset(&sense, 0, sizeof(sense));
    SCSITaskStatus status = kSCSITaskStatus_No_Status;

    IOReturn r = (*handle->mmc)->Inquiry(handle->mmc, &inq, sizeof(inq), &status, &sense);
    if (r == kIOReturnSuccess && status != kSCSITaskStatus_GOOD) r = kIOReturnIOError;
    if (out_ior) *out_ior = r;
    if (r != kIOReturnSuccess) return -1;

    copy_trimmed_ascii((const uint8_t *)inq.VENDOR_IDENTIFICATION, sizeof(inq.VENDOR_IDENTIFICATION), out_vendor, vendor_len);
    copy_trimmed_ascii((const uint8_t *)inq.PRODUCT_IDENTIFICATION, sizeof(inq.PRODUCT_IDENTIFICATION), out_product, product_len);
    copy_trimmed_ascii((const uint8_t *)inq.PRODUCT_REVISION_LEVEL, sizeof(inq.PRODUCT_REVISION_LEVEL), out_revision, revision_len);
    return 0;
}

bool dd_scsi_is_exclusive_available(dd_scsi_handle_t *handle) {
    if (!handle || !handle->taskDev) return false;
    return (*handle->taskDev)->IsExclusiveAccessAvailable(handle->taskDev) != 0;
}

int dd_scsi_obtain_exclusive(dd_scsi_handle_t *handle, int32_t *out_ior) {
    if (!handle || !handle->taskDev) return -1;
    if (handle->hasExclusive) {
        if (out_ior) *out_ior = kIOReturnSuccess;
        return 0;
    }
    IOReturn r = (*handle->taskDev)->ObtainExclusiveAccess(handle->taskDev);
    if (out_ior) *out_ior = r;
    if (r == kIOReturnSuccess) {
        handle->hasExclusive = true;
        return 0;
    }
    return -1;
}

int dd_scsi_release_exclusive(dd_scsi_handle_t *handle, int32_t *out_ior) {
    if (!handle || !handle->taskDev) return -1;
    if (!handle->hasExclusive) {
        if (out_ior) *out_ior = kIOReturnSuccess;
        return 0;
    }
    IOReturn r = (*handle->taskDev)->ReleaseExclusiveAccess(handle->taskDev);
    handle->hasExclusive = false;
    if (out_ior) *out_ior = r;
    return (r == kIOReturnSuccess) ? 0 : -1;
}

int dd_scsi_exec_cdb(
    dd_scsi_handle_t *handle,
    const uint8_t *cdb,
    uint8_t cdb_len,
    dd_scsi_direction_t direction,
    void *buffer,
    uint32_t buffer_len,
    uint32_t timeout_ms,
    dd_scsi_exec_result_t *out_result
) {
    if (!out_result) return -1;
    memset(out_result, 0, sizeof(*out_result));
    out_result->task_status = kSCSITaskStatus_No_Status;
    if (!handle || !handle->taskDev || !handle->hasExclusive || !cdb ||
        cdb_len == 0 || cdb_len > sizeof(SCSICommandDescriptorBlock) ||
        (direction != DD_SCSI_DIR_NONE && direction != DD_SCSI_DIR_READ && direction != DD_SCSI_DIR_WRITE) ||
        (buffer_len > 0 && (!buffer || direction == DD_SCSI_DIR_NONE))) {
        out_result->io_return = kIOReturnBadArgument;
        return -1;
    }

    SCSITaskInterface **task = (*handle->taskDev)->CreateSCSITask(handle->taskDev);
    if (!task) {
        out_result->io_return = kIOReturnNoMemory;
        return -1;
    }

    SCSICommandDescriptorBlock cdbBuf;
    memset(cdbBuf, 0, sizeof(cdbBuf));
    memcpy(cdbBuf, cdb, cdb_len);
    IOReturn setupRet = (*task)->SetCommandDescriptorBlock(task, cdbBuf, cdb_len);
    if (setupRet != kIOReturnSuccess) {
        (*task)->Release(task);
        out_result->io_return = setupRet;
        return -1;
    }

    UInt8 xferDir = kSCSIDataTransfer_NoDataTransfer;
    if (direction == DD_SCSI_DIR_READ) xferDir = kSCSIDataTransfer_FromTargetToInitiator;
    else if (direction == DD_SCSI_DIR_WRITE) xferDir = kSCSIDataTransfer_FromInitiatorToTarget;

    IOVirtualRange range;
    if (xferDir != kSCSIDataTransfer_NoDataTransfer && buffer && buffer_len > 0) {
        range.address = (IOVirtualAddress)buffer;
        range.length = buffer_len;
        setupRet = (*task)->SetScatterGatherEntries(task, &range, 1, buffer_len, xferDir);
    } else {
        setupRet = (*task)->SetScatterGatherEntries(task, NULL, 0, 0, kSCSIDataTransfer_NoDataTransfer);
    }
    if (setupRet != kIOReturnSuccess) {
        (*task)->Release(task);
        out_result->io_return = setupRet;
        return -1;
    }

    setupRet = (*task)->SetTimeoutDuration(task, timeout_ms > 0 ? timeout_ms : 15000);
    if (setupRet != kIOReturnSuccess) {
        (*task)->Release(task);
        out_result->io_return = setupRet;
        return -1;
    }

    SCSI_Sense_Data sense;
    memset(&sense, 0, sizeof(sense));
    SCSITaskStatus taskStatus = kSCSITaskStatus_No_Status;
    UInt64 transferred = 0;

    IOReturn r = (*task)->ExecuteTaskSync(task, &sense, &taskStatus, &transferred);
    (*task)->Release(task);

    if (r == kIOReturnSuccess && transferred > buffer_len) r = kIOReturnOverrun;
    out_result->io_return = r;
    out_result->task_status = (uint32_t)taskStatus;
    out_result->transferred = transferred;
    out_result->sense_key = sense.SENSE_KEY & 0x0F;
    out_result->asc = sense.ADDITIONAL_SENSE_CODE;
    out_result->ascq = sense.ADDITIONAL_SENSE_CODE_QUALIFIER;
    memcpy(out_result->sense_raw, &sense, sizeof(sense) < 18 ? sizeof(sense) : 18);

    return (r == kIOReturnSuccess) ? 0 : -1;
}

void dd_scsi_close(dd_scsi_handle_t *handle) {
    if (!handle) return;
    if (handle->hasExclusive && handle->taskDev) {
        (*handle->taskDev)->ReleaseExclusiveAccess(handle->taskDev);
        handle->hasExclusive = false;
    }
    if (handle->taskDev) {
        (*handle->taskDev)->Release(handle->taskDev);
        handle->taskDev = NULL;
    }
    if (handle->mmc) {
        (*handle->mmc)->Release(handle->mmc);
        handle->mmc = NULL;
    }
    if (handle->plugIn) {
        IODestroyPlugInInterface(handle->plugIn);
        handle->plugIn = NULL;
    }
    if (handle->service != IO_OBJECT_NULL) {
        IOObjectRelease(handle->service);
        handle->service = IO_OBJECT_NULL;
    }
    free(handle);
}
