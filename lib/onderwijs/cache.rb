module Onderwijs
  # Small process-wide TTL cache for public reference data (code lists, goal
  # filters, class group catalogues). Never stores API keys or project data.
  module Cache
    TTL = 24 * 60 * 60
    MAX_ENTRIES = 200

    @store = {}
    @mutex = Mutex.new

    class << self
      def fetch(key, ttl: TTL)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        entry = @mutex.synchronize { @store[key] }
        return entry[:value] if entry && entry[:expires_at] > now

        value = yield
        @mutex.synchronize do
          @store.delete(@store.keys.first) while @store.size >= MAX_ENTRIES
          @store[key] = { value: value, expires_at: now + ttl }
        end
        value
      end

      def clear
        @mutex.synchronize { @store.clear }
      end
    end
  end
end
