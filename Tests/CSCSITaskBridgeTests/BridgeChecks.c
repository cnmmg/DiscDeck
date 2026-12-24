// Offline only. Exercise the same bridge against local in-memory vtables.
#include <assert.h>
#include <stdio.h>
#include "../../Sources/CSCSITaskBridge/CSCSITaskBridge.c"

enum scenario { NORMAL, NO_TASK, BAD_CDB, BAD_BUFFER, BAD_TIMEOUT, GONE, TOO_LONG, CHECK_CONDITION };
static enum scenario mode;
static int acquired, released, closed, allocated, freed, executed;
static UInt32 expected_timeout;
static UInt64 expected_bytes;
static UInt8 expected_direction;
static SCSITaskInterface task;
static SCSITaskInterface *task_ptr = &task;
static SCSITaskDeviceInterface device;
static SCSITaskDeviceInterface *device_ptr = &device;

static IOReturn obtain(void *self) {
    assert(self == &device_ptr);
    ++acquired;
    return kIOReturnSuccess;
}
static IOReturn unlock(void *self) {
    assert(self == &device_ptr);
    ++released;
    return kIOReturnSuccess;
}
static ULONG close_device(void *self) {
    assert(self == &device_ptr);
    ++closed;
    return 0;
}
static SCSITaskInterface **create_task(void *self) {
    assert(self == &device_ptr);
    if (mode == NO_TASK) return NULL;
    ++allocated;
    return &task_ptr;
}
static ULONG free_task(void *self) {
    assert(self == &task_ptr);
    ++freed;
    return 0;
}
static IOReturn set_command(void *self, UInt8 *command, UInt8 length) {
    assert(self == &task_ptr && length == 10 && command[0] == 0x28);
    return mode == BAD_CDB ? kIOReturnBadArgument : kIOReturnSuccess;
}
static IOReturn set_buffer(void *self, SCSITaskSGElement *entries, UInt8 count, UInt64 bytes, UInt8 direction) {
    assert(self == &task_ptr && direction == expected_direction && bytes == expected_bytes);
    if (bytes) {
        assert(count == 1 && entries && entries[0].address && entries[0].length == bytes);
    } else {
        assert(count == 0 && !entries);
    }
    return mode == BAD_BUFFER ? kIOReturnBadArgument : kIOReturnSuccess;
}
static IOReturn set_timeout(void *self, UInt32 timeout) {
    assert(self == &task_ptr && timeout == expected_timeout);
    return mode == BAD_TIMEOUT ? kIOReturnUnsupported : kIOReturnSuccess;
}
static IOReturn execute(void *self, SCSI_Sense_Data *sense, SCSITaskStatus *status, UInt64 *bytes) {
    assert(self == &task_ptr && *bytes == 0 && *status == kSCSITaskStatus_No_Status);
    ++executed;
    if (mode == GONE) return kIOReturnNoDevice;
    if (mode == CHECK_CONDITION) {
        *status = kSCSITaskStatus_CHECK_CONDITION;
        sense->SENSE_KEY = 6;
        sense->ADDITIONAL_SENSE_CODE = 0x28;
        sense->ADDITIONAL_SENSE_CODE_QUALIFIER = 1;
        return kIOReturnSuccess;
    }
    *status = kSCSITaskStatus_GOOD;
    *bytes = expected_bytes + (mode == TOO_LONG ? 1U : 0U);
    return kIOReturnSuccess;
}

int main(void) {
    char small[4] = "abc";
    const void *keys[] = { CFSTR("Property") };
    const void *values[] = { CFSTR("测试超长光驱名") };
    CFDictionaryRef props = CFDictionaryCreate(NULL, keys, values, 1, NULL, NULL);
    assert(props);
    copy_cfstring_prop(props, keys[0], small, sizeof(small));
    assert(small[0] == 0 && small[3] == 0);
    CFRelease(props);
    task.Release = free_task;
    task.SetCommandDescriptorBlock = set_command;
    task.SetScatterGatherEntries = set_buffer;
    task.SetTimeoutDuration = set_timeout;
    task.ExecuteTaskSync = execute;
    device.ObtainExclusiveAccess = obtain;
    device.ReleaseExclusiveAccess = unlock;
    device.CreateSCSITask = create_task;
    device.Release = close_device;
    uint8_t cdb[17] = {0x28}, data[2048] = {0};
    int32_t ior = 0;
    dd_scsi_exec_result_t result;
    for (int pass = 0; pass < 1000; ++pass) {
        dd_scsi_handle_t *h = calloc(1, sizeof(*h));
        assert(h);
        h->taskDev = &device_ptr;
        assert(dd_scsi_exec_cdb(h, cdb, 10, DD_SCSI_DIR_NONE, NULL, 0, 0, &result) != 0);
        assert(result.io_return == kIOReturnBadArgument && result.task_status != kSCSITaskStatus_GOOD);
        assert(dd_scsi_obtain_exclusive(h, &ior) == 0 && !ior);
        assert(dd_scsi_obtain_exclusive(h, NULL) == 0 && acquired == pass + 1);
        assert(dd_scsi_exec_cdb(h, cdb, 17, DD_SCSI_DIR_NONE, NULL, 0, 0, &result) != 0);
        assert(dd_scsi_exec_cdb(h, cdb, 10, DD_SCSI_DIR_READ, NULL, 1, 0, &result) != 0);
        assert(dd_scsi_exec_cdb(h, cdb, 10, DD_SCSI_DIR_NONE, data, 1, 0, &result) != 0);
        assert(dd_scsi_exec_cdb(h, cdb, 10, (dd_scsi_direction_t)99, NULL, 0, 0, &result) != 0);
        expected_direction = kSCSIDataTransfer_FromTargetToInitiator;
        expected_bytes = sizeof(data);
        expected_timeout = 15000;
        for (mode = NORMAL; mode <= CHECK_CONDITION; ++mode) {
            int rc = dd_scsi_exec_cdb(h, cdb, 10, DD_SCSI_DIR_READ, data, sizeof(data), 0, &result);
            assert(allocated == freed);
            if (mode == NORMAL) {
                assert(rc == 0 && result.transferred == sizeof(data));
            } else if (mode == CHECK_CONDITION) {
                assert(rc == 0 && result.task_status == kSCSITaskStatus_CHECK_CONDITION);
                assert(result.sense_key == 6 && result.asc == 0x28 && result.ascq == 1);
            } else {
                assert(rc != 0 && result.io_return != kIOReturnSuccess);
                if (mode == GONE) assert(result.io_return == kIOReturnNoDevice);
                if (mode == TOO_LONG) assert(result.io_return == kIOReturnOverrun);
            }
        }
        mode = NORMAL;
        expected_direction = kSCSIDataTransfer_FromInitiatorToTarget;
        expected_timeout = 1200;
        assert(dd_scsi_exec_cdb(h, cdb, 10, DD_SCSI_DIR_WRITE, data, sizeof(data), 1200, &result) == 0);
        expected_direction = kSCSIDataTransfer_NoDataTransfer;
        expected_bytes = 0;
        assert(dd_scsi_exec_cdb(h, cdb, 10, DD_SCSI_DIR_NONE, NULL, 0, 1200, &result) == 0);
        if (pass % 2) {
            assert(dd_scsi_release_exclusive(h, &ior) == 0 && !ior);
            assert(dd_scsi_release_exclusive(h, NULL) == 0);
        }
        dd_scsi_close(h);
        assert(acquired == released && closed == released && allocated == freed);
    }
    assert(acquired == 1000 && allocated == 9000 && executed == 6000);
    printf("PASS  C bridge offline cycles=%d task allocations=%d releases=%d mock executions=%d\n",
           acquired, allocated, freed, executed);
    return 0;
}
