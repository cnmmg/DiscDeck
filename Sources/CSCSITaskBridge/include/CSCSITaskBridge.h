#ifndef CSCSI_TASK_BRIDGE_H
#define CSCSI_TASK_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <removefile.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct dd_scsi_handle dd_scsi_handle_t;

typedef enum {
    DD_SCSI_DIR_NONE = 0,
    DD_SCSI_DIR_READ = 1,   // Target -> Initiator
    DD_SCSI_DIR_WRITE = 2   // Initiator -> Target
} dd_scsi_direction_t;

typedef struct {
    uint64_t registry_entry_id;
    uint64_t optical_drive_registry_id;
    char vendor[16];
    char product[32];
    char revision[16];
    char io_class[64];
} dd_scsi_drive_info_t;

typedef struct {
    int32_t io_return;
    uint32_t task_status;
    uint64_t transferred;
    uint8_t sense_key;
    uint8_t asc;
    uint8_t ascq;
    uint8_t sense_raw[18];
} dd_scsi_exec_result_t;

/// Enumerates all IOKit `SCSITaskAuthoringDevice` optical drives without locking them.
int dd_scsi_list_drives(dd_scsi_drive_info_t *out_drives, int max_drives);

/// Opens an IOKit `MMCDeviceInterface` + `SCSITaskDeviceInterface` handle for a specific drive registry entry ID.
int dd_scsi_open(uint64_t registry_entry_id, dd_scsi_handle_t **out_handle, int32_t *out_ior);

/// Sends a standard MMC Inquiry without requiring exclusive access.
int dd_scsi_inquiry(
    dd_scsi_handle_t *handle,
    char *out_vendor, size_t vendor_len,
    char *out_product, size_t product_len,
    char *out_revision, size_t revision_len,
    int32_t *out_ior
);

/// Checks if exclusive access is currently available.
bool dd_scsi_is_exclusive_available(dd_scsi_handle_t *handle);

/// Obtains exclusive access (quiescing in-kernel storage drivers). Fails with kIOReturnBusy if a volume is mounted.
int dd_scsi_obtain_exclusive(dd_scsi_handle_t *handle, int32_t *out_ior);

/// Releases exclusive access (unquiescing in-kernel storage drivers).
int dd_scsi_release_exclusive(dd_scsi_handle_t *handle, int32_t *out_ior);

/// Executes an arbitrary raw SCSI CDB (6..16 bytes) synchronously on an exclusively-held handle.
int dd_scsi_exec_cdb(
    dd_scsi_handle_t *handle,
    const uint8_t *cdb,
    uint8_t cdb_len,
    dd_scsi_direction_t direction,
    void *buffer,
    uint32_t buffer_len,
    uint32_t timeout_ms,
    dd_scsi_exec_result_t *out_result
);

/// Safely releases exclusive access (if held) and destroys all IOKit plugin interfaces.
void dd_scsi_close(dd_scsi_handle_t *handle);

#ifdef __cplusplus
}
#endif

#endif // CSCSI_TASK_BRIDGE_H
