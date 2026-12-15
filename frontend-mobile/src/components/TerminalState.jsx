import { View, Text } from '@tarojs/components'

// #3514: single shared terminal-state presentation for H5 / weapp.
// Full-screen #FDFBF7 canvas, centered muted text. Optional header keeps the
// H5 navigation bar for pages that render one (e.g. ContentPage).
export default function TerminalState({ message, header = null }) {
  if (header) {
    return (
      <View
        data-testid="terminal-state"
        style={{ backgroundColor: '#FDFBF7' }}
        className="min-h-screen flex flex-col"
      >
        {header}
        <View className="flex-1 flex items-center justify-center">
          <Text className="text-zinc-400 font-medium">{message}</Text>
        </View>
      </View>
    )
  }

  return (
    <View
      data-testid="terminal-state"
      style={{ backgroundColor: '#FDFBF7' }}
      className="min-h-screen flex items-center justify-center"
    >
      <Text className="text-zinc-400 font-medium">{message}</Text>
    </View>
  )
}
