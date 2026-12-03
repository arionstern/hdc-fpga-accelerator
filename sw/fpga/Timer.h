#ifndef TIMER_H
#define TIMER_H

#include <chrono>

class Timer {
public:
  Timer() noexcept = default;
  ~Timer() = default;

  // Start or restart timing from zero.
  void start() noexcept;
  void stop() noexcept;

  // Seconds elapsed since start(). While running, this value continues to
  // increase. A timer that has never been started reports zero.
  [[nodiscard]] double elapsedTime() const noexcept;
  [[nodiscard]] bool running() const noexcept;

private:
  using Clock = std::chrono::steady_clock;

  Clock::time_point start_time_{};
  Clock::time_point stop_time_{};
  bool started_ = false;
  bool running_ = false;
};

#endif
