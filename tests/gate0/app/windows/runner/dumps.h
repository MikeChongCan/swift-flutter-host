#ifndef RUNNER_DUMPS_H_
#define RUNNER_DUMPS_H_

#include <string>

// For the test only: writes the memory of this process to files, for a debugger. GATE_DUMPS names the folder; without it nothing happens.

// Call first in the program. From then on a crash leaves a file `crash-<process>-<number>.dmp`, and the program ends as it would without this.
void StartDumps();

// Writes `<name>-<process>.dmp` now. Returns whether it worked.
bool WriteDump(const std::string& name);

#endif  // RUNNER_DUMPS_H_
