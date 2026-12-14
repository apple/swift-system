/* SPDX-License-Identifier: (GPL-2.0 WITH Linux-syscall-note) OR MIT */
/*
 * Header file for the io_uring interface.
 *
 * Copyright (C) 2019 Jens Axboe
 * Copyright (C) 2019 Christoph Hellwig
 */
#ifndef SWIFT_SYSTEM_VENDORED_IO_URING_H
#define SWIFT_SYSTEM_VENDORED_IO_URING_H

// Adapted by Utilities/vendor-liburing.py, see Utilities/README-liburing.md.
// Swift System uses the MIT option for its license, see LICENSE-liburing.txt.

// Silence warnings about the GNU extensions below.
#pragma GCC system_header

struct swift_io_uring_kernel_timespec {
    long long tv_sec;
    long long tv_nsec;
};

#ifdef __cplusplus
extern "C" {
#endif

/*
 * IO submission data structure (Submission Queue Entry)
 */
struct swift_io_uring_sqe {
	unsigned char	opcode;		/* type of operation for this sqe */
	unsigned char	flags;		/* SWIFT_IOSQE_ flags */
	unsigned short	ioprio;		/* ioprio for the request */
	int	fd;		/* file descriptor to do IO on */
	union {
		unsigned long long	off;	/* offset into file */
		unsigned long long	addr2;
		struct {
			unsigned int	cmd_op;
			unsigned int	__pad1;
		};
	};
	union {
		unsigned long long	addr;	/* pointer to buffer or iovecs */
		unsigned long long	splice_off_in;
		struct {
			unsigned int	level;
			unsigned int	optname;
		};
	};
	unsigned int	len;		/* buffer size or number of iovecs */
	union {
		int	rw_flags;
		unsigned int		fsync_flags;
		unsigned short		poll_events;	/* compatibility */
		unsigned int		poll32_events;	/* word-reversed for BE */
		unsigned int		sync_range_flags;
		unsigned int		msg_flags;
		unsigned int		timeout_flags;
		unsigned int		accept_flags;
		unsigned int		cancel_flags;
		unsigned int		open_flags;
		unsigned int		statx_flags;
		unsigned int		fadvise_advice;
		unsigned int		splice_flags;
		unsigned int		rename_flags;
		unsigned int		unlink_flags;
		unsigned int		hardlink_flags;
		unsigned int		xattr_flags;
		unsigned int		msg_ring_flags;
		unsigned int		uring_cmd_flags;
		unsigned int		waitid_flags;
		unsigned int		futex_flags;
		unsigned int		install_fd_flags;
		unsigned int		nop_flags;
		unsigned int		pipe_flags;
	};
	unsigned long long	user_data;	/* data to be passed back at completion time */
	/* pack this to avoid bogus arm OABI complaints */
	union {
		/* index into fixed buffers, if used */
		unsigned short	buf_index;
		/* for grouped buffer selection */
		unsigned short	buf_group;
	} __attribute__((packed));
	/* personality to use, if used */
	unsigned short	personality;
	union {
		int	splice_fd_in;
		unsigned int	file_index;
		unsigned int	zcrx_ifq_idx;
		unsigned int	optlen;
		struct {
			unsigned short	addr_len;
			unsigned short	__pad3[1];
		};
	};
	union {
		struct {
			unsigned long long	addr3;
			unsigned long long	__pad2[1];
		};
		unsigned long long	optval;
		/*
		 * If the ring is initialized with SWIFT_IORING_SETUP_SQE128, then
		 * this field is used for 80 bytes of arbitrary command data
		 */
		unsigned char	cmd[0];
	};
};

/*
 * If sqe->file_index is set to this for opcodes that instantiate a new
 * direct descriptor (like openat/openat2/accept), then swift_io_uring will allocate
 * an available direct descriptor instead of having the application pass one
 * in. The picked direct descriptor will be returned in cqe->res, or -ENFILE
 * if the space is full.
 */
#define SWIFT_IORING_FILE_INDEX_ALLOC		(~0U)

enum swift_io_uring_sqe_flags_bit {
	SWIFT_IOSQE_FIXED_FILE_BIT,
	SWIFT_IOSQE_IO_DRAIN_BIT,
	SWIFT_IOSQE_IO_LINK_BIT,
	SWIFT_IOSQE_IO_HARDLINK_BIT,
	SWIFT_IOSQE_ASYNC_BIT,
	SWIFT_IOSQE_BUFFER_SELECT_BIT,
	SWIFT_IOSQE_CQE_SKIP_SUCCESS_BIT,
};

/*
 * sqe->flags
 */
/* use fixed fileset */
#define SWIFT_IOSQE_FIXED_FILE	(1U << SWIFT_IOSQE_FIXED_FILE_BIT)
/* issue after inflight IO */
#define SWIFT_IOSQE_IO_DRAIN		(1U << SWIFT_IOSQE_IO_DRAIN_BIT)
/* links next sqe */
#define SWIFT_IOSQE_IO_LINK		(1U << SWIFT_IOSQE_IO_LINK_BIT)
/* like LINK, but stronger */
#define SWIFT_IOSQE_IO_HARDLINK	(1U << SWIFT_IOSQE_IO_HARDLINK_BIT)
/* always go async */
#define SWIFT_IOSQE_ASYNC		(1U << SWIFT_IOSQE_ASYNC_BIT)
/* select buffer from sqe->buf_group */
#define SWIFT_IOSQE_BUFFER_SELECT	(1U << SWIFT_IOSQE_BUFFER_SELECT_BIT)
/* don't post CQE if request succeeded */
#define SWIFT_IOSQE_CQE_SKIP_SUCCESS	(1U << SWIFT_IOSQE_CQE_SKIP_SUCCESS_BIT)

/*
 * swift_io_uring_setup() flags
 */
#define SWIFT_IORING_SETUP_IOPOLL	(1U << 0)	/* swift_io_context is polled */
#define SWIFT_IORING_SETUP_SQPOLL	(1U << 1)	/* SQ poll thread */
#define SWIFT_IORING_SETUP_SQ_AFF	(1U << 2)	/* sq_thread_cpu is valid */
#define SWIFT_IORING_SETUP_CQSIZE	(1U << 3)	/* app defines CQ size */
#define SWIFT_IORING_SETUP_CLAMP	(1U << 4)	/* clamp SQ/CQ ring sizes */
#define SWIFT_IORING_SETUP_ATTACH_WQ	(1U << 5)	/* attach to existing wq */
#define SWIFT_IORING_SETUP_R_DISABLED	(1U << 6)	/* start with ring disabled */
#define SWIFT_IORING_SETUP_SUBMIT_ALL	(1U << 7)	/* continue submit on error */
/*
 * Cooperative task running. When requests complete, they often require
 * forcing the submitter to transition to the kernel to complete. If this
 * flag is set, work will be done when the task transitions anyway, rather
 * than force an inter-processor interrupt reschedule. This avoids interrupting
 * a task running in userspace, and saves an IPI.
 */
#define SWIFT_IORING_SETUP_COOP_TASKRUN	(1U << 8)
/*
 * If COOP_TASKRUN is set, get notified if task work is available for
 * running and a kernel transition would be needed to run it. This sets
 * SWIFT_IORING_SQ_TASKRUN in the sq ring flags. Not valid with COOP_TASKRUN.
 */
#define SWIFT_IORING_SETUP_TASKRUN_FLAG	(1U << 9)
#define SWIFT_IORING_SETUP_SQE128		(1U << 10) /* SQEs are 128 byte */
#define SWIFT_IORING_SETUP_CQE32		(1U << 11) /* CQEs are 32 byte */
/*
 * Only one task is allowed to submit requests
 */
#define SWIFT_IORING_SETUP_SINGLE_ISSUER	(1U << 12)

/*
 * Defer running task work to get events.
 * Rather than running bits of task work whenever the task transitions
 * try to do it just before it is needed.
 */
#define SWIFT_IORING_SETUP_DEFER_TASKRUN	(1U << 13)

/*
 * Application provides the memory for the rings
 */
#define SWIFT_IORING_SETUP_NO_MMAP		(1U << 14)

/*
 * Register the ring fd in itself for use with
 * SWIFT_IORING_REGISTER_USE_REGISTERED_RING; return a registered fd index rather
 * than an fd.
 */
#define SWIFT_IORING_SETUP_REGISTERED_FD_ONLY	(1U << 15)

/*
 * Removes indirection through the SQ index array.
 */
#define SWIFT_IORING_SETUP_NO_SQARRAY		(1U << 16)

/* Use hybrid poll in iopoll process */
#define SWIFT_IORING_SETUP_HYBRID_IOPOLL	(1U << 17)

enum swift_io_uring_op {
	SWIFT_IORING_OP_NOP,
	SWIFT_IORING_OP_READV,
	SWIFT_IORING_OP_WRITEV,
	SWIFT_IORING_OP_FSYNC,
	SWIFT_IORING_OP_READ_FIXED,
	SWIFT_IORING_OP_WRITE_FIXED,
	SWIFT_IORING_OP_POLL_ADD,
	SWIFT_IORING_OP_POLL_REMOVE,
	SWIFT_IORING_OP_SYNC_FILE_RANGE,
	SWIFT_IORING_OP_SENDMSG,
	SWIFT_IORING_OP_RECVMSG,
	SWIFT_IORING_OP_TIMEOUT,
	SWIFT_IORING_OP_TIMEOUT_REMOVE,
	SWIFT_IORING_OP_ACCEPT,
	SWIFT_IORING_OP_ASYNC_CANCEL,
	SWIFT_IORING_OP_LINK_TIMEOUT,
	SWIFT_IORING_OP_CONNECT,
	SWIFT_IORING_OP_FALLOCATE,
	SWIFT_IORING_OP_OPENAT,
	SWIFT_IORING_OP_CLOSE,
	SWIFT_IORING_OP_FILES_UPDATE,
	SWIFT_IORING_OP_STATX,
	SWIFT_IORING_OP_READ,
	SWIFT_IORING_OP_WRITE,
	SWIFT_IORING_OP_FADVISE,
	SWIFT_IORING_OP_MADVISE,
	SWIFT_IORING_OP_SEND,
	SWIFT_IORING_OP_RECV,
	SWIFT_IORING_OP_OPENAT2,
	SWIFT_IORING_OP_EPOLL_CTL,
	SWIFT_IORING_OP_SPLICE,
	SWIFT_IORING_OP_PROVIDE_BUFFERS,
	SWIFT_IORING_OP_REMOVE_BUFFERS,
	SWIFT_IORING_OP_TEE,
	SWIFT_IORING_OP_SHUTDOWN,
	SWIFT_IORING_OP_RENAMEAT,
	SWIFT_IORING_OP_UNLINKAT,
	SWIFT_IORING_OP_MKDIRAT,
	SWIFT_IORING_OP_SYMLINKAT,
	SWIFT_IORING_OP_LINKAT,
	SWIFT_IORING_OP_MSG_RING,
	SWIFT_IORING_OP_FSETXATTR,
	SWIFT_IORING_OP_SETXATTR,
	SWIFT_IORING_OP_FGETXATTR,
	SWIFT_IORING_OP_GETXATTR,
	SWIFT_IORING_OP_SOCKET,
	SWIFT_IORING_OP_URING_CMD,
	SWIFT_IORING_OP_SEND_ZC,
	SWIFT_IORING_OP_SENDMSG_ZC,
	SWIFT_IORING_OP_READ_MULTISHOT,
	SWIFT_IORING_OP_WAITID,
	SWIFT_IORING_OP_FUTEX_WAIT,
	SWIFT_IORING_OP_FUTEX_WAKE,
	SWIFT_IORING_OP_FUTEX_WAITV,
	SWIFT_IORING_OP_FIXED_FD_INSTALL,
	SWIFT_IORING_OP_FTRUNCATE,
	SWIFT_IORING_OP_BIND,
	SWIFT_IORING_OP_LISTEN,
	SWIFT_IORING_OP_RECV_ZC,
	SWIFT_IORING_OP_EPOLL_WAIT,
	SWIFT_IORING_OP_READV_FIXED,
	SWIFT_IORING_OP_WRITEV_FIXED,
	SWIFT_IORING_OP_PIPE,

	/* this goes last, obviously */
	SWIFT_IORING_OP_LAST,
};

/*
 * sqe->uring_cmd_flags		top 8bits aren't available for userspace
 * SWIFT_IORING_URING_CMD_FIXED	use registered buffer; pass this flag
 *				along with setting sqe->buf_index.
 */
#define SWIFT_IORING_URING_CMD_FIXED	(1U << 0)
#define SWIFT_IORING_URING_CMD_MASK	SWIFT_IORING_URING_CMD_FIXED


/*
 * sqe->fsync_flags
 */
#define SWIFT_IORING_FSYNC_DATASYNC	(1U << 0)

/*
 * sqe->timeout_flags
 */
#define SWIFT_IORING_TIMEOUT_ABS		(1U << 0)
#define SWIFT_IORING_TIMEOUT_UPDATE		(1U << 1)
#define SWIFT_IORING_TIMEOUT_BOOTTIME		(1U << 2)
#define SWIFT_IORING_TIMEOUT_REALTIME		(1U << 3)
#define SWIFT_IORING_LINK_TIMEOUT_UPDATE	(1U << 4)
#define SWIFT_IORING_TIMEOUT_ETIME_SUCCESS	(1U << 5)
#define SWIFT_IORING_TIMEOUT_MULTISHOT	(1U << 6)
#define SWIFT_IORING_TIMEOUT_CLOCK_MASK	(SWIFT_IORING_TIMEOUT_BOOTTIME | SWIFT_IORING_TIMEOUT_REALTIME)
#define SWIFT_IORING_TIMEOUT_UPDATE_MASK	(SWIFT_IORING_TIMEOUT_UPDATE | SWIFT_IORING_LINK_TIMEOUT_UPDATE)
/*
 * sqe->splice_flags
 * extends splice(2) flags
 */
#define SWIFT_SPLICE_F_FD_IN_FIXED	(1U << 31) /* the last bit of unsigned int */

/*
 * POLL_ADD flags. Note that since sqe->poll_events is the flag space, the
 * command flags for POLL_ADD are stored in sqe->len.
 *
 * SWIFT_IORING_POLL_ADD_MULTI	Multishot poll. Sets SWIFT_IORING_CQE_F_MORE if
 *				the poll handler will continue to report
 *				CQEs on behalf of the same SQE.
 *
 * SWIFT_IORING_POLL_UPDATE		Update existing poll request, matching
 *				sqe->addr as the old user_data field.
 *
 * SWIFT_IORING_POLL_LEVEL		Level triggered poll.
 */
#define SWIFT_IORING_POLL_ADD_MULTI	(1U << 0)
#define SWIFT_IORING_POLL_UPDATE_EVENTS	(1U << 1)
#define SWIFT_IORING_POLL_UPDATE_USER_DATA	(1U << 2)
#define SWIFT_IORING_POLL_ADD_LEVEL		(1U << 3)

/*
 * ASYNC_CANCEL flags.
 *
 * SWIFT_IORING_ASYNC_CANCEL_ALL	Cancel all requests that match the given key
 * SWIFT_IORING_ASYNC_CANCEL_FD	Key off 'fd' for cancelation rather than the
 *				request 'user_data'
 * SWIFT_IORING_ASYNC_CANCEL_ANY	Match any request
 * SWIFT_IORING_ASYNC_CANCEL_FD_FIXED	'fd' passed in is a fixed descriptor
 * SWIFT_IORING_ASYNC_CANCEL_USERDATA	Match on user_data, default for no other key
 * SWIFT_IORING_ASYNC_CANCEL_OP	Match request based on opcode
 */
#define SWIFT_IORING_ASYNC_CANCEL_ALL	(1U << 0)
#define SWIFT_IORING_ASYNC_CANCEL_FD	(1U << 1)
#define SWIFT_IORING_ASYNC_CANCEL_ANY	(1U << 2)
#define SWIFT_IORING_ASYNC_CANCEL_FD_FIXED	(1U << 3)
#define SWIFT_IORING_ASYNC_CANCEL_USERDATA	(1U << 4)
#define SWIFT_IORING_ASYNC_CANCEL_OP	(1U << 5)

/*
 * send/sendmsg and recv/recvmsg flags (sqe->ioprio)
 *
 * SWIFT_IORING_RECVSEND_POLL_FIRST	If set, instead of first attempting to send
 *				or receive and arm poll if that yields an
 *				-EAGAIN result, arm poll upfront and skip
 *				the initial transfer attempt.
 *
 * SWIFT_IORING_RECV_MULTISHOT	Multishot recv. Sets SWIFT_IORING_CQE_F_MORE if
 *				the handler will continue to report
 *				CQEs on behalf of the same SQE.
 *
 * SWIFT_IORING_RECVSEND_FIXED_BUF	Use registered buffers, the index is stored in
 *				the buf_index field.
 *
 * SWIFT_IORING_SEND_ZC_REPORT_USAGE
 *				If set, SEND[MSG]_ZC should report
 *				the zerocopy usage in cqe.res
 *				for the SWIFT_IORING_CQE_F_NOTIF cqe.
 *				0 is reported if zerocopy was actually possible.
 *				SWIFT_IORING_NOTIF_USAGE_ZC_COPIED if data was copied
 *				(at least partially).
 *
 * SWIFT_IORING_RECVSEND_BUNDLE	Used with SWIFT_IOSQE_BUFFER_SELECT. If set, send or
 *				recv will grab as many buffers from the buffer
 *				group ID given and send them all. The completion
 *				result 	will be the number of buffers send, with
 *				the starting buffer ID in cqe->flags as per
 *				usual for provided buffer usage. The buffers
 *				will be	contiguous from the starting buffer ID.
 *
 * SWIFT_IORING_SEND_VECTORIZED	If set, SEND[_ZC] will take a pointer to a swift_io_vec
 *				to allow vectorized send operations.
 */
#define SWIFT_IORING_RECVSEND_POLL_FIRST	(1U << 0)
#define SWIFT_IORING_RECV_MULTISHOT		(1U << 1)
#define SWIFT_IORING_RECVSEND_FIXED_BUF	(1U << 2)
#define SWIFT_IORING_SEND_ZC_REPORT_USAGE	(1U << 3)
#define SWIFT_IORING_RECVSEND_BUNDLE		(1U << 4)
#define SWIFT_IORING_SEND_VECTORIZED		(1U << 5)

/*
 * cqe.res for SWIFT_IORING_CQE_F_NOTIF if
 * SWIFT_IORING_SEND_ZC_REPORT_USAGE was requested
 *
 * It should be treated as a flag, all other
 * bits of cqe.res should be treated as reserved!
 */
#define SWIFT_IORING_NOTIF_USAGE_ZC_COPIED    (1U << 31)

/*
 * accept flags stored in sqe->ioprio
 */
#define SWIFT_IORING_ACCEPT_MULTISHOT	(1U << 0)
#define SWIFT_IORING_ACCEPT_DONTWAIT	(1U << 1)
#define SWIFT_IORING_ACCEPT_POLL_FIRST	(1U << 2)

/*
 * SWIFT_IORING_OP_MSG_RING command types, stored in sqe->addr
 */
enum swift_io_uring_msg_ring_flags {
	SWIFT_IORING_MSG_DATA,	/* pass sqe->len as 'res' and off as user_data */
	SWIFT_IORING_MSG_SEND_FD,	/* send a registered fd to another ring */
};

/*
 * SWIFT_IORING_OP_MSG_RING flags (sqe->msg_ring_flags)
 *
 * SWIFT_IORING_MSG_RING_CQE_SKIP	Don't post a CQE to the target ring. Not
 *				applicable for SWIFT_IORING_MSG_DATA, obviously.
 */
#define SWIFT_IORING_MSG_RING_CQE_SKIP	(1U << 0)
/* Pass through the flags from sqe->file_index to cqe->flags */
#define SWIFT_IORING_MSG_RING_FLAGS_PASS	(1U << 1)

/*
 * SWIFT_IORING_OP_FIXED_FD_INSTALL flags (sqe->install_fd_flags)
 *
 * SWIFT_IORING_FIXED_FD_NO_CLOEXEC	Don't mark the fd as O_CLOEXEC
 */
#define SWIFT_IORING_FIXED_FD_NO_CLOEXEC	(1U << 0)

/*
 * SWIFT_IORING_OP_NOP flags (sqe->nop_flags)
 *
 * SWIFT_IORING_NOP_INJECT_RESULT	Inject result from sqe->result
 */
#define SWIFT_IORING_NOP_INJECT_RESULT	(1U << 0)

/*
 * IO completion data structure (Completion Queue Entry)
 */
struct swift_io_uring_cqe {
	unsigned long long	user_data;	/* sqe->user_data value passed back */
	int	res;		/* result code for this event */
	unsigned int	flags;

	/*
	 * If the ring is initialized with SWIFT_IORING_SETUP_CQE32, then this field
	 * contains 16-bytes of padding, doubling the size of the CQE.
	 */
	unsigned long long big_cqe[];
};

/*
 * cqe->flags
 *
 * SWIFT_IORING_CQE_F_BUFFER	If set, the upper 16 bits are the buffer ID
 * SWIFT_IORING_CQE_F_MORE	If set, parent SQE will generate more CQE entries
 * SWIFT_IORING_CQE_F_SOCK_NONEMPTY	If set, more data to read after socket recv
 * SWIFT_IORING_CQE_F_NOTIF	Set for notification CQEs. Can be used to distinct
 * 			them from sends.
 * SWIFT_IORING_CQE_F_BUF_MORE If set, the buffer ID set in the completion will get
 *			more completions. In other words, the buffer is being
 *			partially consumed, and will be used by the kernel for
 *			more completions. This is only set for buffers used via
 *			the incremental buffer consumption, as provided by
 *			a ring buffer setup with SWIFT_IOU_PBUF_RING_INC. For any
 *			other provided buffer type, all completions with a
 *			buffer passed back is automatically returned to the
 *			application.
 */
#define SWIFT_IORING_CQE_F_BUFFER		(1U << 0)
#define SWIFT_IORING_CQE_F_MORE		(1U << 1)
#define SWIFT_IORING_CQE_F_SOCK_NONEMPTY	(1U << 2)
#define SWIFT_IORING_CQE_F_NOTIF		(1U << 3)
#define SWIFT_IORING_CQE_F_BUF_MORE		(1U << 4)

#define SWIFT_IORING_CQE_BUFFER_SHIFT		16

/*
 * Magic offsets for the application to mmap the data it needs
 */
#define SWIFT_IORING_OFF_SQ_RING		0ULL
#define SWIFT_IORING_OFF_CQ_RING		0x8000000ULL
#define SWIFT_IORING_OFF_SQES			0x10000000ULL
#define SWIFT_IORING_OFF_PBUF_RING		0x80000000ULL
#define SWIFT_IORING_OFF_PBUF_SHIFT		16
#define SWIFT_IORING_OFF_MMAP_MASK		0xf8000000ULL

/*
 * Filled with the offset for mmap(2)
 */
struct swift_io_sqring_offsets {
	unsigned int head;
	unsigned int tail;
	unsigned int ring_mask;
	unsigned int ring_entries;
	unsigned int flags;
	unsigned int dropped;
	unsigned int array;
	unsigned int resv1;
	unsigned long long user_addr;
};

/*
 * sq_ring->flags
 */
#define SWIFT_IORING_SQ_NEED_WAKEUP	(1U << 0) /* needs swift_io_uring_enter wakeup */
#define SWIFT_IORING_SQ_CQ_OVERFLOW	(1U << 1) /* CQ ring is overflown */
#define SWIFT_IORING_SQ_TASKRUN	(1U << 2) /* task should enter the kernel */

struct swift_io_cqring_offsets {
	unsigned int head;
	unsigned int tail;
	unsigned int ring_mask;
	unsigned int ring_entries;
	unsigned int overflow;
	unsigned int cqes;
	unsigned int flags;
	unsigned int resv1;
	unsigned long long user_addr;
};

/*
 * cq_ring->flags
 */

/* disable eventfd notifications */
#define SWIFT_IORING_CQ_EVENTFD_DISABLED	(1U << 0)

/*
 * swift_io_uring_enter(2) flags
 */
#define SWIFT_IORING_ENTER_GETEVENTS		(1U << 0)
#define SWIFT_IORING_ENTER_SQ_WAKEUP		(1U << 1)
#define SWIFT_IORING_ENTER_SQ_WAIT		(1U << 2)
#define SWIFT_IORING_ENTER_EXT_ARG		(1U << 3)
#define SWIFT_IORING_ENTER_REGISTERED_RING	(1U << 4)
#define SWIFT_IORING_ENTER_ABS_TIMER		(1U << 5)
#define SWIFT_IORING_ENTER_EXT_ARG_REG	(1U << 6)
#define SWIFT_IORING_ENTER_NO_IOWAIT		(1U << 7)

/*
 * Passed in for swift_io_uring_setup(2). Copied back with updated info on success
 */
struct swift_io_uring_params {
	unsigned int sq_entries;
	unsigned int cq_entries;
	unsigned int flags;
	unsigned int sq_thread_cpu;
	unsigned int sq_thread_idle;
	unsigned int features;
	unsigned int wq_fd;
	unsigned int resv[3];
	struct swift_io_sqring_offsets sq_off;
	struct swift_io_cqring_offsets cq_off;
};

/*
 * swift_io_uring_params->features flags
 */
#define SWIFT_IORING_FEAT_SINGLE_MMAP		(1U << 0)
#define SWIFT_IORING_FEAT_NODROP		(1U << 1)
#define SWIFT_IORING_FEAT_SUBMIT_STABLE	(1U << 2)
#define SWIFT_IORING_FEAT_RW_CUR_POS		(1U << 3)
#define SWIFT_IORING_FEAT_CUR_PERSONALITY	(1U << 4)
#define SWIFT_IORING_FEAT_FAST_POLL		(1U << 5)
#define SWIFT_IORING_FEAT_POLL_32BITS 	(1U << 6)
#define SWIFT_IORING_FEAT_SQPOLL_NONFIXED	(1U << 7)
#define SWIFT_IORING_FEAT_EXT_ARG		(1U << 8)
#define SWIFT_IORING_FEAT_NATIVE_WORKERS	(1U << 9)
#define SWIFT_IORING_FEAT_RSRC_TAGS		(1U << 10)
#define SWIFT_IORING_FEAT_CQE_SKIP		(1U << 11)
#define SWIFT_IORING_FEAT_LINKED_FILE		(1U << 12)
#define SWIFT_IORING_FEAT_REG_REG_RING	(1U << 13)
#define SWIFT_IORING_FEAT_RECVSEND_BUNDLE	(1U << 14)
#define SWIFT_IORING_FEAT_MIN_TIMEOUT		(1U << 15)
#define SWIFT_IORING_FEAT_RW_ATTR		(1U << 16)
#define SWIFT_IORING_FEAT_NO_IOWAIT		(1U << 17)

/*
 * swift_io_uring_register(2) opcodes and arguments
 */
enum swift_io_uring_register_op {
	SWIFT_IORING_REGISTER_BUFFERS			= 0,
	SWIFT_IORING_UNREGISTER_BUFFERS		= 1,
	SWIFT_IORING_REGISTER_FILES			= 2,
	SWIFT_IORING_UNREGISTER_FILES			= 3,
	SWIFT_IORING_REGISTER_EVENTFD			= 4,
	SWIFT_IORING_UNREGISTER_EVENTFD		= 5,
	SWIFT_IORING_REGISTER_FILES_UPDATE		= 6,
	SWIFT_IORING_REGISTER_EVENTFD_ASYNC		= 7,
	SWIFT_IORING_REGISTER_PROBE			= 8,
	SWIFT_IORING_REGISTER_PERSONALITY		= 9,
	SWIFT_IORING_UNREGISTER_PERSONALITY		= 10,
	SWIFT_IORING_REGISTER_RESTRICTIONS		= 11,
	SWIFT_IORING_REGISTER_ENABLE_RINGS		= 12,

	/* extended with tagging */
	SWIFT_IORING_REGISTER_FILES2			= 13,
	SWIFT_IORING_REGISTER_FILES_UPDATE2		= 14,
	SWIFT_IORING_REGISTER_BUFFERS2		= 15,
	SWIFT_IORING_REGISTER_BUFFERS_UPDATE		= 16,

	/* set/clear io-wq thread affinities */
	SWIFT_IORING_REGISTER_IOWQ_AFF		= 17,
	SWIFT_IORING_UNREGISTER_IOWQ_AFF		= 18,

	/* set/get max number of io-wq workers */
	SWIFT_IORING_REGISTER_IOWQ_MAX_WORKERS	= 19,

	/* register/unregister swift_io_uring fd with the ring */
	SWIFT_IORING_REGISTER_RING_FDS		= 20,
	SWIFT_IORING_UNREGISTER_RING_FDS		= 21,

	/* register ring based provide buffer group */
	SWIFT_IORING_REGISTER_PBUF_RING		= 22,
	SWIFT_IORING_UNREGISTER_PBUF_RING		= 23,

	/* sync cancelation API */
	SWIFT_IORING_REGISTER_SYNC_CANCEL		= 24,

	/* register a range of fixed file slots for automatic slot allocation */
	SWIFT_IORING_REGISTER_FILE_ALLOC_RANGE	= 25,

	/* return status information for a buffer group */
	SWIFT_IORING_REGISTER_PBUF_STATUS		= 26,

	/* set/clear busy poll settings */
	SWIFT_IORING_REGISTER_NAPI			= 27,
	SWIFT_IORING_UNREGISTER_NAPI			= 28,

	SWIFT_IORING_REGISTER_CLOCK			= 29,

	/* clone registered buffers from source ring to current ring */
	SWIFT_IORING_REGISTER_CLONE_BUFFERS		= 30,

	/* send MSG_RING without having a ring */
	SWIFT_IORING_REGISTER_SEND_MSG_RING		= 31,

	/* register a netdev hw rx queue for zerocopy */
	SWIFT_IORING_REGISTER_ZCRX_IFQ		= 32,

	/* resize CQ ring */
	SWIFT_IORING_REGISTER_RESIZE_RINGS		= 33,

	SWIFT_IORING_REGISTER_MEM_REGION		= 34,

	/* this goes last */
	SWIFT_IORING_REGISTER_LAST,

	/* flag added to the opcode to use a registered ring fd */
	SWIFT_IORING_REGISTER_USE_REGISTERED_RING	= 1U << 31
};

/* io-wq worker categories */
enum swift_io_wq_type {
	SWIFT_IO_WQ_BOUND,
	SWIFT_IO_WQ_UNBOUND,
};

/* deprecated, see struct swift_io_uring_rsrc_update */
struct swift_io_uring_files_update {
	unsigned int offset;
	unsigned int resv;
	unsigned long long __attribute__((aligned(8))) /* int * */ fds;
};

enum {
	/* initialise with user provided memory pointed by user_addr */
	SWIFT_IORING_MEM_REGION_TYPE_USER		= 1,
};

struct swift_io_uring_region_desc {
	unsigned long long user_addr;
	unsigned long long size;
	unsigned int flags;
	unsigned int id;
	unsigned long long mmap_offset;
	unsigned long long __resv[4];
};

enum {
	/* expose the region as registered wait arguments */
	SWIFT_IORING_MEM_REGION_REG_WAIT_ARG		= 1,
};

struct swift_io_uring_mem_region_reg {
	unsigned long long region_uptr; /* struct swift_io_uring_region_desc * */
	unsigned long long flags;
	unsigned long long __resv[2];
};

/*
 * Register a fully sparse file space, rather than pass in an array of all
 * -1 file descriptors.
 */
#define SWIFT_IORING_RSRC_REGISTER_SPARSE	(1U << 0)

struct swift_io_uring_rsrc_register {
	unsigned int nr;
	unsigned int flags;
	unsigned long long resv2;
	unsigned long long __attribute__((aligned(8))) data;
	unsigned long long __attribute__((aligned(8))) tags;
};

struct swift_io_uring_rsrc_update {
	unsigned int offset;
	unsigned int resv;
	unsigned long long __attribute__((aligned(8))) data;
};

struct swift_io_uring_rsrc_update2 {
	unsigned int offset;
	unsigned int resv;
	unsigned long long __attribute__((aligned(8))) data;
	unsigned long long __attribute__((aligned(8))) tags;
	unsigned int nr;
	unsigned int resv2;
};

/* Skip updating fd indexes set to this value in the fd table */
#define SWIFT_IORING_REGISTER_FILES_SKIP	(-2)

#define SWIFT_IO_URING_OP_SUPPORTED	(1U << 0)

struct swift_io_uring_probe_op {
	unsigned char op;
	unsigned char resv;
	unsigned short flags;	/* SWIFT_IO_URING_OP_* flags */
	unsigned int resv2;
};

struct swift_io_uring_probe {
	unsigned char last_op;	/* last opcode supported */
	unsigned char ops_len;	/* length of ops[] array below */
	unsigned short resv;
	unsigned int resv2[3];
	struct swift_io_uring_probe_op ops[];
};

struct swift_io_uring_restriction {
	unsigned short opcode;
	union {
		unsigned char register_op; /* SWIFT_IORING_RESTRICTION_REGISTER_OP */
		unsigned char sqe_op;      /* SWIFT_IORING_RESTRICTION_SQE_OP */
		unsigned char sqe_flags;   /* SWIFT_IORING_RESTRICTION_SQE_FLAGS_* */
	};
	unsigned char resv;
	unsigned int resv2[3];
};

struct swift_io_uring_clock_register {
	unsigned int	clockid;
	unsigned int	__resv[3];
};

enum {
	SWIFT_IORING_REGISTER_SRC_REGISTERED	= (1U << 0),
	SWIFT_IORING_REGISTER_DST_REPLACE	= (1U << 1),
};

struct swift_io_uring_clone_buffers {
	unsigned int	src_fd;
	unsigned int	flags;
	unsigned int	src_off;
	unsigned int	dst_off;
	unsigned int	nr;
	unsigned int	pad[3];
};

struct swift_io_uring_buf {
	unsigned long long	addr;
	unsigned int	len;
	unsigned short	bid;
	unsigned short	resv;
};

struct swift_io_uring_buf_ring {
	union {
		/*
		 * To avoid spilling into more pages than we need to, the
		 * ring tail is overlaid with the swift_io_uring_buf->resv field.
		 */
		struct {
			unsigned long long	resv1;
			unsigned int	resv2;
			unsigned short	resv3;
			unsigned short	tail;
		};
		struct swift_io_uring_buf	bufs[0];
	};
};

/*
 * Flags for SWIFT_IORING_REGISTER_PBUF_RING.
 *
 * SWIFT_IOU_PBUF_RING_MMAP:	If set, kernel will allocate the memory for the ring.
 *			The application must not set a ring_addr in struct
 *			swift_io_uring_buf_reg, instead it must subsequently call
 *			mmap(2) with the offset set as:
 *			SWIFT_IORING_OFF_PBUF_RING | (bgid << SWIFT_IORING_OFF_PBUF_SHIFT)
 *			to get a virtual mapping for the ring.
 * SWIFT_IOU_PBUF_RING_INC:	If set, buffers consumed from this buffer ring can be
 *			consumed incrementally. Normally one (or more) buffers
 *			are fully consumed. With incremental consumptions, it's
 *			feasible to register big ranges of buffers, and each
 *			use of it will consume only as much as it needs. This
 *			requires that both the kernel and application keep
 *			track of where the current read/recv index is at.
 */
enum swift_io_uring_register_pbuf_ring_flags {
	SWIFT_IOU_PBUF_RING_MMAP	= 1,
	SWIFT_IOU_PBUF_RING_INC	= 2,
};

/* argument for SWIFT_IORING_(UN)REGISTER_PBUF_RING */
struct swift_io_uring_buf_reg {
	unsigned long long	ring_addr;
	unsigned int	ring_entries;
	unsigned short	bgid;
	unsigned short	flags;
	unsigned long long	resv[3];
};

/* argument for SWIFT_IORING_REGISTER_PBUF_STATUS */
struct swift_io_uring_buf_status {
	unsigned int	buf_group;	/* input */
	unsigned int	head;		/* output */
	unsigned int	resv[8];
};

/* argument for SWIFT_IORING_(UN)REGISTER_NAPI */
struct swift_io_uring_napi {
	unsigned int	busy_poll_to;
	unsigned char	prefer_busy_poll;
	unsigned char	pad[3];
	unsigned long long	resv;
};

/*
 * swift_io_uring_restriction->opcode values
 */
enum swift_io_uring_register_restriction_op {
	/* Allow an swift_io_uring_register(2) opcode */
	SWIFT_IORING_RESTRICTION_REGISTER_OP		= 0,

	/* Allow an sqe opcode */
	SWIFT_IORING_RESTRICTION_SQE_OP		= 1,

	/* Allow sqe flags */
	SWIFT_IORING_RESTRICTION_SQE_FLAGS_ALLOWED	= 2,

	/* Require sqe flags (these flags must be set on each submission) */
	SWIFT_IORING_RESTRICTION_SQE_FLAGS_REQUIRED	= 3,

	SWIFT_IORING_RESTRICTION_LAST
};

enum {
	SWIFT_IORING_REG_WAIT_TS		= (1U << 0),
};

/*
 * Argument for swift_io_uring_enter(2) with
 * SWIFT_IORING_GETEVENTS | SWIFT_IORING_ENTER_EXT_ARG_REG set, where the actual argument
 * is an index into a previously registered fixed wait region described by
 * the below structure.
 */
struct swift_io_uring_reg_wait {
	struct swift_io_uring_kernel_timespec	ts;
	unsigned int				min_wait_usec;
	unsigned int				flags;
	unsigned long long				sigmask;
	unsigned int				sigmask_sz;
	unsigned int				pad[3];
	unsigned long long				pad2[2];
};

/*
 * Argument for swift_io_uring_enter(2) with SWIFT_IORING_GETEVENTS | SWIFT_IORING_ENTER_EXT_ARG
 */
struct swift_io_uring_getevents_arg {
	unsigned long long	sigmask;
	unsigned int	sigmask_sz;
	unsigned int	min_wait_usec;
	unsigned long long	ts;
};

/*
 * Argument for SWIFT_IORING_REGISTER_SYNC_CANCEL
 */
struct swift_io_uring_sync_cancel_reg {
	unsigned long long				addr;
	int				fd;
	unsigned int				flags;
	struct swift_io_uring_kernel_timespec	timeout;
	unsigned char				opcode;
	unsigned char				pad[7];
	unsigned long long				pad2[3];
};

/*
 * Argument for SWIFT_IORING_REGISTER_FILE_ALLOC_RANGE
 * The range is specified as [off, off + len)
 */
struct swift_io_uring_file_index_range {
	unsigned int	off;
	unsigned int	len;
	unsigned long long	resv;
};

struct swift_io_uring_recvmsg_out {
	unsigned int namelen;
	unsigned int controllen;
	unsigned int payloadlen;
	unsigned int flags;
};

/*
 * Argument for SWIFT_IORING_OP_URING_CMD when file is a socket
 */
enum swift_io_uring_socket_op {
	SWIFT_SOCKET_URING_OP_SIOCINQ		= 0,
	SWIFT_SOCKET_URING_OP_SIOCOUTQ,
	SWIFT_SOCKET_URING_OP_GETSOCKOPT,
	SWIFT_SOCKET_URING_OP_SETSOCKOPT,
	SWIFT_SOCKET_URING_OP_TX_TIMESTAMP,
};

/*
 * SWIFT_SOCKET_URING_OP_TX_TIMESTAMP definitions
 */

#define SWIFT_IORING_TIMESTAMP_HW_SHIFT	16
/* The cqe->flags bit from which the timestamp type is stored */
#define SWIFT_IORING_TIMESTAMP_TYPE_SHIFT	(SWIFT_IORING_TIMESTAMP_HW_SHIFT + 1)
/* The cqe->flags flag signifying whether it's a hardware timestamp */
#define SWIFT_IORING_CQE_F_TSTAMP_HW		((unsigned int)1 << SWIFT_IORING_TIMESTAMP_HW_SHIFT)

struct swift_io_timespec {
	unsigned long long		tv_sec;
	unsigned long long		tv_nsec;
};

/* Zero copy receive refill queue entry */
struct swift_io_uring_zcrx_rqe {
	unsigned long long	off;
	unsigned int	len;
	unsigned int	__pad;
};

struct swift_io_uring_zcrx_cqe {
	unsigned long long	off;
	unsigned long long	__pad;
};

/* The bit from which area id is encoded into offsets */
#define SWIFT_IORING_ZCRX_AREA_SHIFT	48
#define SWIFT_IORING_ZCRX_AREA_MASK	(~(((unsigned long long)1 << SWIFT_IORING_ZCRX_AREA_SHIFT) - 1))

struct swift_io_uring_zcrx_offsets {
	unsigned int	head;
	unsigned int	tail;
	unsigned int	rqes;
	unsigned int	__resv2;
	unsigned long long	__resv[2];
};

enum swift_io_uring_zcrx_area_flags {
	SWIFT_IORING_ZCRX_AREA_DMABUF		= 1,
};

struct swift_io_uring_zcrx_area_reg {
	unsigned long long	addr;
	unsigned long long	len;
	unsigned long long	rq_area_token;
	unsigned int	flags;
	unsigned int	dmabuf_fd;
	unsigned long long	__resv2[2];
};

/*
 * Argument for SWIFT_IORING_REGISTER_ZCRX_IFQ
 */
struct swift_io_uring_zcrx_ifq_reg {
	unsigned int	if_idx;
	unsigned int	if_rxq;
	unsigned int	rq_entries;
	unsigned int	flags;

	unsigned long long	area_ptr; /* pointer to struct swift_io_uring_zcrx_area_reg */
	unsigned long long	region_ptr; /* struct swift_io_uring_region_desc * */

	struct swift_io_uring_zcrx_offsets offsets;
	unsigned int	zcrx_id;
	unsigned int	__resv2;
	unsigned long long	__resv[3];
};

#ifdef __cplusplus
}
#endif

#endif
