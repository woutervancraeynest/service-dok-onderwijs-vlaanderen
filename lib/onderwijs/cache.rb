module Onderwijs
  # Small process-wide TTL cache for public reference data (code lists, goal
  # filters, class group catalogues). Never stores API keys or project data.
  # Misses for the same key load once; other threads wait for that load.
  module Cache
    TTL = 24 * 60 * 60
    MAX_ENTRIES = 200

    @store = {}
    @locks = Hash.new { |hash, key| hash[key] = Mutex.new }
    @mutex = Mutex.new

    class << self
      def fetch(key, ttl: TTL)
        value = read(key)
        return value unless value.nil?

        lock = @mutex.synchronize { @locks[key] }
        lock.synchronize do
          value = read(key)
          return value unless value.nil?

          value = yield
          write(key, value, ttl)
          value
        end
      end

      def clear
        @mutex.synchronize do
          @store.clear
          @locks.clear
        end
      end

      private

      def read(key)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        entry = @mutex.synchronize { @store[key] }
        entry[:value] if entry && entry[:expires_at] > now
      end

      def write(key, value, ttl)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        @mutex.synchronize do
          if @store.size >= MAX_ENTRIES
            @store.delete_if { |_, entry| entry[:expires_at] <= now }
            @store.delete(@store.keys.first) while @store.size >= MAX_ENTRIES
          end
          @store[key] = { value: value, expires_at: now + ttl }
        end
      end
    end
  end
end
