require "garnet-ecs"
require "garnet-scene"
require "garnet-scene-data/runtime"
require "./garnet-behaviors/waypoint_patrol"
require "./garnet-behaviors/proximity_greet"
require "./garnet-behaviors/wander_agent"
require "./garnet-behaviors/perch_flier"
require "./garnet-behaviors/herd_agent"

module Garnet::Behaviors
  # Registers all pure data AI behavior schemas on *registry*.
  def self.register(registry : Garnet::SceneData::Registry) : Nil
    registry.register(WaypointPatrol) unless registry.schema?("garnet.behavior.waypoint_patrol")
    registry.register(ProximityGreet) unless registry.schema?("garnet.behavior.proximity_greet")
    registry.register(WanderAgent) unless registry.schema?("garnet.behavior.wander_agent")
    registry.register(PerchFlier) unless registry.schema?("garnet.behavior.perch_flier")
    registry.register(HerdAgent) unless registry.schema?("garnet.behavior.herd_agent")
  end

  # Pure data/schema plugin registering all `Garnet::Behaviors` components into
  # `SceneData::Registry`. Never removed when individual behavior plugins are
  # disabled or replaced.
  class SchemaPlugin
    include Garnet::Plugin

    def build(world : Garnet::World) : Nil
      registry = world.resource(Garnet::SceneData::Registry) { Garnet::SceneData::Registry.new }
      Behaviors.register(registry)
    end
  end

  # Composable plugin group installing `Behaviors::SchemaPlugin` plus all 5
  # built-in swappable AI behavior plugins.
  #
  # ```
  # world.add_plugins(
  #   Garnet::Behaviors::Plugins.new
  #     .disable(Garnet::Behaviors::HerdAgentPlugin)
  # )
  # ```
  class Plugins < Garnet::PluginGroup
    def initialize
      super()
      add(SchemaPlugin.new)
      add(ProximityGreetPlugin.new)
      add(WaypointPatrolPlugin.new)
      add(WanderAgentPlugin.new)
      add(PerchFlierPlugin.new)
      add(HerdAgentPlugin.new)
    end
  end
end
