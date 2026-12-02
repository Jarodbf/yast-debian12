# Debian 12 port of YaST: minimal replacement for yast2-storage-ng.
#
# yast2-storage-ng (libstorage-ng) is not ported. yast-network only asks the
# staging devicegraph whether "/" lives on a network device (to avoid
# shutting the network down under a NFS/iSCSI root). This answers that
# question for the running system with findmnt/lsblk.
require "open3"

module Y2Storage
  # Entry point used as Y2Storage::StorageManager.instance.staging
  class StorageManager
    def self.instance
      @instance ||= new
    end

    # Used by the yast-network test suite (test_helper.rb)
    def self.create_test_instance
      @instance = new
    end

    def staging
      @staging ||= Devicegraph.new
    end

    def probed
      staging
    end
  end

  # Only the queries used by yast-network are implemented.
  class Devicegraph
    # Filesystem types that are network filesystems
    NETWORK_FS = %w[nfs nfs4 cifs smb3 smbfs ceph glusterfs fuse.sshfs fuse.glusterfs 9p].freeze
    # lsblk TRAN values meaning the block device is reached over the network
    NETWORK_TRANSPORTS = %w[iscsi fcoe].freeze

    # @param mountpoint [String]
    # @return [Boolean] true if the filesystem mounted at mountpoint is a
    #   network filesystem or sits on a network block device (iSCSI, FCoE)
    def filesystem_in_network?(mountpoint)
      fstype, source = run("findmnt", "-n", "-o", "FSTYPE,SOURCE", "--target", mountpoint).split
      return false if fstype.nil?
      return true if NETWORK_FS.include?(fstype)
      return false unless source&.start_with?("/dev/")

      # walk up the device stack (partition, LVM, RAID...) to the disks
      transports = run("lsblk", "-n", "-s", "-o", "TRAN", source).split
      (transports & NETWORK_TRANSPORTS).any?
    end

  private

    def run(*cmd)
      out, status = Open3.capture2(*cmd, err: File::NULL)
      status.success? ? out : ""
    rescue SystemCallError
      ""
    end
  end
end
