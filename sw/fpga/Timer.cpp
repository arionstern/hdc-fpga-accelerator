#include "Timer.h"

void Timer::start() noexcept {
  start_time_ = Clock::now();
  stop_time_ = start_time_;
  started_ = true;
  running_ = true;
}

void Timer::stop() noexcept {
  if (running_) {
    stop_time_ = Clock::now();
    running_ = false;
  }
}

double Timer::elapsedTime() const noexcept {
  if (!started_) {
    return 0.0;
  }

  const auto end_time = running_ ? Clock::now() : stop_time_;
  return std::chrono::duration<double>(end_time - start_time_).count();
}

bool Timer::running() const noexcept { return running_; }
