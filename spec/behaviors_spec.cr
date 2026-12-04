require "spec"
require "../src/garnet-behaviors"

module BehaviorSpec
  class Log
    class_property greetings = [] of String
  end

  @[Garnet::SceneData::Action(slot: Garnet::SceneData::Triggers::EVENT, id: "behavior_spec.greet", version: 1)]
  struct GreetAction
    include Garnet::SceneData::Authored

    @[Garnet::SceneData::Property]
    getter line : String = "Hello!"

    def initialize(@line = "Hello!")
    end

    def call(event : Garnet::SceneData::TriggerEvent) : Nil
      Log.greetings << "#{event.zone_id}:#{line}"
    end
  end
end

describe Garnet::Behaviors do
  it "drives WaypointPatrol, ProximityGreet, WanderAgent, PerchFlier, and HerdAgent from SceneData" do
    BehaviorSpec::Log.greetings.clear

    world = Garnet::World.new
    world.add_plugin(Garnet::SceneData::SchemaPlugin.new { |r| r.register_all(BehaviorSpec) })
    world.add_plugins(Garnet::Behaviors::Plugins.new)

    registry = world.resource(Garnet::SceneData::Registry)
    scene_json = {
      "version" => 1,
      "root"    => {
        "id"       => "village",
        "children" => [
          {
            "id"         => "player",
            "components" => [
              {"type" => "garnet.transform3d", "version" => 1, "values" => {"x" => 20.0, "y" => 0.0, "z" => 0.0}},
              {"type" => "garnet.character_controller3d", "version" => 1, "values" => {} of String => JSON::Any},
            ],
          },
          {
            "id"         => "maren",
            "components" => [
              {"type" => "garnet.transform3d", "version" => 1, "values" => {"x" => 0.0, "y" => 0.0, "z" => 0.0}},
              {"type" => "garnet.flipbook3d", "version" => 1, "values" => {"columns" => 4, "rows" => 4}},
              {
                "type"    => "garnet.behavior.waypoint_patrol",
                "version" => 1,
                "values"  => {
                  "waypoints"     => [[4.0, 0.0, 0.0], [0.0, 0.0, 0.0]],
                  "speed"         => 4.0,
                  "pause_seconds" => 0.1,
                },
              },
              {
                "type"    => "garnet.behavior.proximity_greet",
                "version" => 1,
                "values"  => {
                  "radius"   => 3.0,
                  "on_greet" => {"id" => "behavior_spec.greet", "version" => 1, "values" => {"line" => "Welcome!"}},
                },
              },
            ],
          },
          {
            "id"         => "cat",
            "components" => [
              {"type" => "garnet.transform3d", "version" => 1, "values" => {"x" => -5.0, "y" => 0.0, "z" => 0.0}},
              {"type" => "garnet.behavior.wander_agent", "version" => 1, "values" => {"home" => [-5.0, 0.0, 0.0], "roam_radius" => 4.0, "idle_min" => 0.25, "idle_max" => 0.5}},
            ],
          },
          {
            "id"         => "gull",
            "components" => [
              {"type" => "garnet.transform3d", "version" => 1, "values" => {"x" => 10.0, "y" => 2.0, "z" => 0.0}},
              {"type" => "garnet.behavior.perch_flier", "version" => 1, "values" => {"perches" => [[10.0, 2.0, 0.0], [16.0, 3.0, 2.0]], "spook_radius" => 3.5}},
            ],
          },
          {
            "id"         => "goat_a",
            "components" => [
              {"type" => "garnet.transform3d", "version" => 1, "values" => {"x" => -12.0, "y" => 0.0, "z" => 0.0}},
              {"type" => "garnet.behavior.herd_agent", "version" => 1, "values" => {"herd_tag" => "hill", "home" => [-12.0, 0.0, 0.0], "separation_radius" => 2.0}},
            ],
          },
          {
            "id"         => "goat_b",
            "components" => [
              {"type" => "garnet.transform3d", "version" => 1, "values" => {"x" => -12.4, "y" => 0.0, "z" => 0.0}},
              {"type" => "garnet.behavior.herd_agent", "version" => 1, "values" => {"herd_tag" => "hill", "home" => [-12.0, 0.0, 0.0], "separation_radius" => 2.0}},
            ],
          },
        ],
      },
    }.to_json

    inst = registry.build(scene_json)
    world.adopt(inst.root)
    scene_helper = Garnet::Scene.new

    # 1. WaypointPatrol walks Maren toward x=4; HerdAgent separates overlapping goats
    10.times { world.frame(0.05_f32) }
    maren_x = scene_helper.world_position_3d(inst["maren"]).x
    maren_x.should be > 1.0_f32

    ga_x = scene_helper.world_position_3d(inst["goat_a"]).x
    gb_x = scene_helper.world_position_3d(inst["goat_b"]).x
    (ga_x - gb_x).abs.should be > 0.45_f32

    # 2. Bring player near Maren -> ProximityGreet pauses patrol and fires GreetAction!
    inst["player"] << Garnet::Scene::Components::Transform3D.new(maren_x + 1.0_f32, 0.0_f32, 0.0_f32)
    world.frame(0.05_f32)
    BehaviorSpec::Log.greetings.should eq(["maren:Welcome!"])
    inst["maren"][Garnet::Behaviors::WaypointPatrol].paused?.should be_true

    # 3. Bring player near perched gull -> PerchFlier spooks into Takeoff/Soar!
    inst["player"] << Garnet::Scene::Components::Transform3D.new(10.5_f32, 0.0_f32, 0.0_f32)
    8.times { world.frame(0.05_f32) }
    inst["gull"][Garnet::Behaviors::PerchFlier].state.perched?.should be_false
    scene_helper.world_position_3d(inst["gull"]).y.should be > 2.2_f32
  end

  it "names a runtime greeter without a scene node by its entity id" do
    BehaviorSpec::Log.greetings.clear
    world = Garnet::World.new
    world.add_plugin(Garnet::SceneData::SchemaPlugin.new { |r| r.register_all(BehaviorSpec) })
    world.add_plugins(Garnet::Behaviors::Plugins.new)
    link = Garnet::SceneData::ActionLink(Garnet::SceneData::TriggerEvent).new("behavior_spec.greet", 1,
      Garnet::SceneData::Registry::Values.new, ->(event : Garnet::SceneData::TriggerEvent) { BehaviorSpec::GreetAction.new("Hi").call(event) })
    greeter = world.spawn(Garnet::Scene::Components::Transform3D.new(0_f32, 0_f32, 0_f32),
      Garnet::Behaviors::ProximityGreet.new(radius: 3_f32, on_greet: link))
    world.spawn(Garnet::Scene::Components::Transform3D.new(1_f32, 0_f32, 0_f32), Garnet::SceneData::TriggerActor.new("player"))
    world.frame(0.05_f32)
    BehaviorSpec::Log.greetings.should eq(["entity:#{greeter.id}:Hi"])
  end

  it "supports disabling individual behavior plugins while preserving their SceneData schemas" do
    world = Garnet::World.new
    world.add_plugin(Garnet::SceneData::SchemaPlugin.new)
    world.add_plugins(
      Garnet::Behaviors::Plugins.new
        .disable(Garnet::Behaviors::HerdAgentPlugin)
    )
    world.plugin?(Garnet::Behaviors::HerdAgentPlugin).should be_nil
    world.resource(Garnet::SceneData::Registry).schema?("garnet.behavior.herd_agent").should_not be_nil
  end
end
