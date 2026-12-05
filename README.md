# Fast USB Drive Checker

Windows utility for sampling USB storage and optionally reducing its partition
and formatting it. Double-click `Start.bat` and approve the administrator prompt.
Windows PowerShell 5.1 and Windows storage management tools are required.

**Back up first. Testing and formatting destroy all data on the selected
device.** Do not remove the device while a test is running. Select the device,
the operation and the file system, then press Start.

Quick tests write different patterns at widely separated offsets, then read
them back. They can detect some counterfeits and defects, but **a pass does not
prove the advertised capacity is real**. The search assumes a contiguous
working region and cannot establish the true physical capacity of every card.
Aliasing, intermittent errors and defects in unsampled areas are possible.

The resize-and-format operation additionally writes and reads the entire
proposed region before changing the partition. This can take hours. A successful
test still cannot guarantee future reliability. Replace suspicious devices and
never rely on them for important data. The reported disk capacity may remain
unchanged because partitioning does not reprogram the controller.

Only USB disks with one mounted partition are offered. System and boot disks
are excluded. Formatting recreates the partition table, removes all existing
partitions, and creates one partition inside the tested range. FAT32 formatting
uses the Windows formatter and is limited to 32 GiB; choose exFAT for larger
partitions. FAT32 files cannot exceed 4 GiB.

Source is provided as-is, without warranty. Test on a disposable device before
relying on it; the author is not responsible for lost data.
