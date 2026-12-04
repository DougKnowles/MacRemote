// Process entry point for the Xcode application target.
//
// MacRemoteModule is compiled with -entry-point-function-name MacRemote_main
// so the test bundle can link that library without a second main. The Darwin
// C symbol is _MacRemote_main.

extern int MacRemote_main(int argc, char **argv);

int main(int argc, char **argv) {
    return MacRemote_main(argc, argv);
}
