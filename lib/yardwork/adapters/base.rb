# frozen_string_literal: true

module Yardwork
  module Adapters
    class Base
      def name
        raise NotImplementedError, "#{self.class}#name must be implemented."
      end

      def enabled?
        true
      end

      def start!
        raise NotImplementedError, "#{self.class}#start! must be implemented."
      end

      def stop!
        raise NotImplementedError, "#{self.class}#stop! must be implemented."
      end

      def ready?
        raise NotImplementedError, "#{self.class}#ready? must be implemented."
      end

      def status
        raise NotImplementedError, "#{self.class}#status must be implemented."
      end

      def env
        {}
      end
    end
  end
end
