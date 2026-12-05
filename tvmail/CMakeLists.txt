cmake_minimum_required(VERSION 3.13)
project(tvmail VERSION 1.4.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
# tvmail needs fork(), pipes and a POSIX shell.  There is no native Windows
# build - use Cygwin (or WSL).
if(WIN32)
    message(FATAL_ERROR "tvmail needs a POSIX system: build it on Linux, macOS, "
                        "the BSDs, Cygwin or WSL")
endif()
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release)
endif()

# Before add_subdirectory(tvision), so the bundled build also gets a
# CTestTestfile.cmake and `ctest` doesn't warn about a missing include.
enable_testing()

# The C++ tvmail shares with tvchat (../tvcommon; a source tarball carries
# it as ./tvcommon).  It also finds Turbo Vision and sets TV_SH.
if(NOT DEFINED TVCOMMON_DIR)
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tvcommon/tvcommon.cmake")
        set(TVCOMMON_DIR "${CMAKE_CURRENT_SOURCE_DIR}/tvcommon")
    else()
        set(TVCOMMON_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../tvcommon")
    endif()
endif()
include("${TVCOMMON_DIR}/tvcommon.cmake")

add_executable(tvmail
    src/main.cpp src/app.cpp src/mailwin.cpp src/compose.cpp
    src/addrbook.cpp src/parts.cpp src/signature.cpp src/help.cpp
    src/dialogs.cpp src/backend.cpp src/floydwin.cpp
    ${TVCOMMON_SOURCES})
tvcommon_setup(tvmail)
target_compile_definitions(tvmail PRIVATE TVMAIL_VERSION="${PROJECT_VERSION}")

# --- tests (ctest) -------------------------------------------------------
# backend_unit : stdlib unittest over tvmail-backend (mbox parsing, delete,
#                aliases, lock-sweep, serve framing) - no build needed
# backend_pipe : `tvmail --selftest` - the C++ side forks the serve
#                co-process, handshakes, round-trips a request, spawnLogged
# e2e_tui      : drives the built tvmail in a pty (launch, panes, Tab, body
#                scroll, background F3); exits 77 = skipped where no pty
# e2e_regress  : one pty case per squashed BUGS.md entry, read through a
#                pyte screen model (columns, colours); 77 = no pty or no pyte
find_program(TVMAIL_PYTHON
    NAMES python3 python3.13 python3.12 python3.11 python3.10 python3.9 python)

if(TVMAIL_PYTHON)
    add_test(NAME backend_unit
             COMMAND ${TVMAIL_PYTHON} -m unittest discover
                     -s "${CMAKE_CURRENT_SOURCE_DIR}/tests" -p "test_backend.py")
    # the Usenet service: tvcommon's NNTP client, then the backend's use of it, both against a fake NNTP server
    add_test(NAME nntp_unit
             COMMAND ${TVMAIL_PYTHON} "${TVCOMMON_DIR}/tests/test_tvnntp.py")
    # tv-passwords-setup.sh's chat step, against a fake TLS IRC server (skipped without openssl)
    # tvcommon/ticket-add.sh (tvmail/setup.sh files its passwords as ~/.mu-tickets lines, no ~/.netrc) and the backends finding them
    add_test(NAME ticket_add_unit
             COMMAND ${TVMAIL_PYTHON} "${TVCOMMON_DIR}/tests/test_ticket_add.py")
    add_test(NAME passwords_setup_unit
             COMMAND ${TVMAIL_PYTHON} "${TVCOMMON_DIR}/tests/test_passwords_setup.py")
    add_test(NAME backend_news
             COMMAND ${TVMAIL_PYTHON} -m unittest discover
                     -s "${CMAKE_CURRENT_SOURCE_DIR}/tests" -p "test_news.py")
endif()

# TVMAIL_MODE=local pins it to the on-disk mbox path regardless of any
# ~/.config/tvmail/tvmail.conf on the host - so a client machine's
# --selftest doesn't wander off to a live IMAP server.
add_test(NAME backend_pipe COMMAND tvmail --selftest)
set_tests_properties(backend_pipe PROPERTIES
    ENVIRONMENT "PATH=${CMAKE_CURRENT_SOURCE_DIR}/backend:$ENV{PATH};TVMAIL_MODE=local"
    PASS_REGULAR_EXPRESSION "selftest: served=1 status=0")
if(TVMAIL_PYTHON)
    add_test(NAME e2e_tui
             COMMAND ${TVMAIL_PYTHON}
                     "${CMAKE_CURRENT_SOURCE_DIR}/tests/e2e_tui.py"
                     --bin $<TARGET_FILE:tvmail>
                     --backend-dir "${CMAKE_CURRENT_SOURCE_DIR}/backend")
    set_tests_properties(e2e_tui PROPERTIES SKIP_RETURN_CODE 77 TIMEOUT 120)
    add_test(NAME e2e_regress
             COMMAND ${TVMAIL_PYTHON}
                     "${CMAKE_CURRENT_SOURCE_DIR}/tests/e2e_regress.py"
                     --bin $<TARGET_FILE:tvmail>
                     --backend-dir "${CMAKE_CURRENT_SOURCE_DIR}/backend")
    set_tests_properties(e2e_regress PROPERTIES SKIP_RETURN_CODE 77 TIMEOUT 900)
endif()
# backend_timeout : a backend that answers too slowly is given up on, not waited for (BUGS.md #33)
add_test(NAME backend_timeout
         COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/backend_timeout.sh" $<TARGET_FILE:tvmail>)
set_tests_properties(backend_timeout PROPERTIES TIMEOUT 60 PASS_REGULAR_EXPRESSION "ok: gave up")
# install_roundtrip : cmake --install into a temp prefix, ./uninstall.sh it
add_test(NAME install_roundtrip
         COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/install_roundtrip.sh"
                 "${CMAKE_CURRENT_BINARY_DIR}")
# mail_setup : ../tvcommon/third_party/POSIX/mail-setup's own sandboxed tests (F3 runs
#              its mail-pull); skipped if not fetched.  -LE mail_setup omits it
add_test(NAME mail_setup
         COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/mail_setup.sh")
set_tests_properties(mail_setup PROPERTIES
    SKIP_RETURN_CODE 77 TIMEOUT 300 LABELS mail_setup)

include(GNUInstallDirs)
install(TARGETS tvmail RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(PROGRAMS backend/tvmail-backend DESTINATION ${CMAKE_INSTALL_BINDIR})
# Floyd's levels and tools, shared with tvchat (the backend looks in ../share/tvmail)
install(FILES ${TVCOMMON_DIR}/py/tvfloyd.py ${TVCOMMON_DIR}/py/tvcontacts.py ${TVCOMMON_DIR}/py/tvnntp.py
        DESTINATION ${CMAKE_INSTALL_DATADIR}/tvmail)
install(PROGRAMS ${TVCOMMON_DIR}/py/tvcontacts.py DESTINATION ${CMAKE_INSTALL_BINDIR} RENAME tvcontacts)
# the one place a person types their cpbee password (hidden): files it in ~/.mu-tickets for tvmail, tvcal and tvchat; Floyd's  # allowlist secret: prose
# !setup names it when a login has no password, and never handles one himself
install(PROGRAMS ${TVCOMMON_DIR}/tv-passwords-setup.sh DESTINATION ${CMAKE_INSTALL_BINDIR} RENAME tv-passwords-setup)
install(FILES man/tvmail.1 man/tvmail-backend.1
        DESTINATION ${CMAKE_INSTALL_MANDIR}/man1)
install(FILES README.md INSTALL.md HISTORY.md WHY.md LICENSE AUTHORS WARRANTY
              configure/tvmail.conf.example
        DESTINATION ${CMAKE_INSTALL_DOCDIR})

# --- tarballs (CPack) -------------------------------------------------------
# Binary tarball:  cd build && cpack           -> tvmail-1.2.0-<system>.tar.gz
# (the binary is per-platform; the source tree builds on Linux/macOS/Cygwin)
set(CPACK_GENERATOR "TGZ")
set(CPACK_PACKAGE_NAME "tvmail")
set(CPACK_PACKAGE_VENDOR "Chris Pollitt")
set(CPACK_PACKAGE_CONTACT "Chris Pollitt <chris.pollitt@gmail.com>")
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "Turbo Vision mail client for a local mailbox")
set(CPACK_PACKAGE_VERSION "${PROJECT_VERSION}")
set(CPACK_RESOURCE_FILE_LICENSE "${CMAKE_CURRENT_SOURCE_DIR}/LICENSE")
set(CPACK_PACKAGE_FILE_NAME
    "tvmail-${PROJECT_VERSION}-${CMAKE_SYSTEM_NAME}-${CMAKE_SYSTEM_PROCESSOR}")
set(CPACK_STRIP_FILES ON)

# Source tarball:  cd build && cpack --config CPackSourceConfig.cmake
set(CPACK_SOURCE_GENERATOR "TGZ")
set(CPACK_SOURCE_PACKAGE_FILE_NAME "tvmail-${PROJECT_VERSION}")
set(CPACK_SOURCE_IGNORE_FILES
    "/build/" "/_inst/" "/third_party/" "/\\\\.git/"
    "\\\\.o$" "\\\\.bak$" "/__pycache__/" "\\\\.pyc$")
include(CPack)
