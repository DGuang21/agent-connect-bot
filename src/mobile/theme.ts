import { useColorScheme } from 'react-native';
// Same canvas, sidebar and violet accent as the desktop client.
const light = { bg: '#FCFBF9', surface: '#FFFFFF', soft: '#F3F2F5', text: '#25242B', secondary: '#76737F', faint: '#A09CA8', line: '#E8E5EB', accent: '#645CBD', accentSoft: '#EEEBFA', user: '#EFEEEB', green: '#328163', warning: '#A66D2E', warningBg: '#FAF0DF', danger: '#B44F50' };
const dark: typeof light = { bg: '#191B20', surface: '#202228', soft: '#292C33', text: '#ECEBF0', secondary: '#A29FAB', faint: '#777581', line: '#33353D', accent: '#AAA1F0', accentSoft: '#302C47', user: '#292C33', green: '#77B795', warning: '#DFB87C', warningBg: '#352D23', danger: '#EB9696' };
export function usePalette() { return useColorScheme() === 'dark' ? dark : light; }
