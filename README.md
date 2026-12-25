# Step Sequencer

Step Sequencer adds one new combinator to Factorio 2.1. It works through a list of up to 32 steps in order and outputs the number of the active step as a circuit signal. Use it for processes that must happen in order, such as making a product, emptying the pipe, then making the next one. The whole sequence is a labeled list that you can read and change at a glance.

It works with the base game. Space Age is optional.

## Getting started

1. Research **Step sequencer**. It needs Circuit network and Advanced circuit, and costs 100 automation and logistic science.
2. Craft one from 2 advanced circuits, 2 decider combinators and 5 copper cables.
3. Place it, wire your sensors to its input side, and open it to add steps.
4. Wire its output to your machines or to decider combinators. By default the active step number is sent on signal **S**, so a machine that should run only during step 2 needs the condition `S = 2`.

## Steps

Each step has an optional label and one rule for moving on to the next step:

| Rule | The sequence advances when |
| --- | --- |
| Circuit | A condition is met, such as `Iron plate > 100`. It can read the red wire, the green wire or both, and compare with a number or another signal. |
| Time | The step has been active for the time you set. |
| Hold | You reset it, or advance it by hand. |

## Sequence settings

- **Auto-loop:** on returns to step 1 after the last step. Off stops the sequence and clears the output until it is reset.
- **Global reset:** an optional circuit condition that returns to step 1 from anywhere, and holds there while it is true.
- **Scan:** how often conditions are checked, from every tick to once a second. Slower scanning costs less UPS but can miss short pulses.
- **Output signal:** the signal that carries the step number.

The window also has buttons to reset or advance the sequence by hand. The display on the entity shows the active step.

## Good to know

- The sequencer moves at most one step per scan, so every step number is output for at least one scan.
- Without power, or when frozen on Aquilo, it pauses and keeps its step and timer.
- Blueprints, copy and paste, undo and upgrades keep your settings. Pasted sequencers start at step 1.
- The Each, Anything and Everything signals cannot be used.
- Blueprint parameters do not replace signals set inside a sequencer.

## License

MIT. See [LICENSE](LICENSE).
