;;; hyperguix --- the channel's bootloaders, where Guix looks them up by name
;;;
;;; `guix system delete-generations', `switch-generation' and
;;; `roll-back' rewrite the boot menu with the bootloader named in the
;;; system's parameters file, and they find it by name only among the
;;; public variables of the (gnu bootloader ...) modules of the pulled
;;; channels.  Without this module they stop with "grub-efi-usb-keyboard:
;;; no such bootloader", after deleting the generations but before
;;; rewriting the menu.

(define-module (gnu bootloader hyperguix)
  #:use-module (hyperguix packages grub-usb-keyboard)
  #:re-export (grub-efi-usb-keyboard-bootloader))
