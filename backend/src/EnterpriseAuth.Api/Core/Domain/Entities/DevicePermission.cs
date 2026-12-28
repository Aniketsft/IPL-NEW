using System;
using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace EnterpriseAuth.Api.Core.Domain.Entities
{
    [Table("DevicePermissions")]
    public class DevicePermission
    {
        [Key]
        [DatabaseGenerated(DatabaseGeneratedOption.Identity)]
        [Column("Id")]
        public int Id { get; set; }

        [Required]
        [MaxLength(64)]
        [Column("DeviceId")]
        public string DeviceId { get; set; } = string.Empty;

        [Required]
        [MaxLength(100)]
        [Column("PermissionKey")]
        public string PermissionKey { get; set; } = string.Empty;

        [Column("IsEnabled")]
        public bool IsEnabled { get; set; } = false;

        [Column("UpdatedAtUtc")]
        public DateTime UpdatedAtUtc { get; set; } = DateTime.UtcNow;

        [Required]
        [MaxLength(100)]
        [Column("UpdatedBy")]
        public string UpdatedBy { get; set; } = "SYSTEM";

        [ForeignKey(nameof(DeviceId))]
        public DeviceLocation? Device { get; set; }
    }
}

