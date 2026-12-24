#ifndef RUNNER_TYPIST_H_
#define RUNNER_TYPIST_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <deque>
#include <memory>
#include <string>

// The platform side of the gate 0 test: types and clicks with real window messages, minimizes the window, reads the CPU time.
class Typist {
 public:
  Typist(flutter::BinaryMessenger* messenger, HWND window, HWND view);

  // The runner's window calls this for each of its messages.
  bool Handle(UINT message);

 private:
  using Call = flutter::MethodCall<flutter::EncodableValue>;
  using Result = flutter::MethodResult<flutter::EncodableValue>;
  void OnCall(const Call& call, std::unique_ptr<Result> result);
  void Next();
  void Do(const flutter::EncodableMap& step);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND window_, view_;
  std::deque<flutter::EncodableMap> steps_;
  std::unique_ptr<Result> result_;
  bool is_composing_ = false;
};

#endif  // RUNNER_TYPIST_H_
