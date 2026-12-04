import { Button, Gauge, Host, HStack, Image, Menu, Section, Text } from '@expo/ui/swift-ui';
import { buttonStyle, controlSize, disabled as off, fixedSize, font, foregroundStyle, gaugeStyle, frame, lineLimit, tint } from '@expo/ui/swift-ui/modifiers';
import { effortName, type ComposerMenuProps } from './composer-menu-types';

// Native SwiftUI menus for the per-message options the Agent advertises.
export function ComposerMenu({ caps, options, change, current, disabled, attach, goal, context }: ComposerMenuProps) {
  const models = caps?.models || [], model = models.find(m => m.id === (options.model || current.model));
  const efforts = model?.efforts || [], effort = options.effort || current.effort || model?.defaultEffort;
  const permissions = caps?.permissions || [], permission = permissions.find(p => p.id === (options.permission || current.permission));
  const attachments = !!(caps?.images || caps?.files);
  const groups = [...new Set(models.map(m => m.group || ''))];
  const check = (on: boolean) => on ? 'checkmark' as const : undefined;
  const pill = (label: string, icon: 'cpu' | 'shield' | 'brain') => <HStack spacing={4}>
    <Image systemName={icon === 'cpu' ? 'cpu' : icon === 'shield' ? 'checkmark.shield' : 'brain'} size={12} />
    <Text modifiers={[font({ size: 13, weight: 'medium' }), lineLimit(1)]}>{label}</Text>
    <Image systemName="chevron.up.chevron.down" size={9} />
  </HStack>;
  const more = !!(caps?.skills.length || caps?.modes.length || caps?.plan || caps?.goal || attachments);
  return <Host matchContents style={{ flexShrink: 1 }}>
    <HStack spacing={6} modifiers={[off(disabled)]}>
      {more && <Menu label={<Image systemName="plus" size={17} />} modifiers={[buttonStyle('glass'), controlSize('regular')]}>
        {attachments && <Section title="附件">
          {caps?.images && <Button systemImage="photo.on.rectangle" label="照片图库" onPress={() => attach('photos')} />}
          {caps?.images && <Button systemImage="camera" label="拍照" onPress={() => attach('camera')} />}
          <Button systemImage="doc" label={caps?.files ? '选择文件' : '选择图片文件'} onPress={() => attach('files')} />
        </Section>}
        {(caps?.plan || caps?.goal) && <Section title="任务">
          {caps?.plan && <Button systemImage={options.plan ? 'checkmark' : 'list.bullet.clipboard'} label={options.plan ? '关闭计划模式' : '先制定计划'} onPress={() => change({ plan: !options.plan })} />}
          {caps?.goal && <Button systemImage="scope" label={options.goal ? '修改 Goal' : '设置 Goal'} onPress={goal} />}
        </Section>}
        {!!caps?.modes.length && <Menu label="工作模式" systemImage="dial.medium">
          <Button systemImage={check(!options.mode)} label="默认" onPress={() => change({ mode: undefined })} />
          {caps.modes.map(m => <Button key={m.id} systemImage={check(options.mode === m.id)} label={m.name} onPress={() => change({ mode: m.id })} />)}
        </Menu>}
        {!!caps?.skills.length && <Menu label="Skill" systemImage="sparkles">
          <Button systemImage={check(!options.skill)} label="不使用" onPress={() => change({ skill: undefined })} />
          {caps.skills.map(s => <Button key={s.name + (s.path || '')} systemImage={check(options.skill?.name === s.name)} label={s.name} onPress={() => change({ skill: s })} />)}
        </Menu>}
      </Menu>}
      {!!models.length && <Menu label={pill(model?.name || '模型', 'cpu')} modifiers={[buttonStyle('glass'), controlSize('small'), fixedSize({ horizontal: false })]}>
        {groups.map(g => <Section key={g} title={g || undefined}>
          {models.filter(m => (m.group || '') === g).map(m => <Button key={m.id} systemImage={check(m.id === model?.id)} label={m.name} onPress={() => change({ model: m.id === current.model ? undefined : m.id, effort: undefined })} />)}
        </Section>)}
      </Menu>}
      {efforts.length > 1 && <Menu label={pill(effortName(effort || ''), 'brain')} modifiers={[buttonStyle('glass'), controlSize('small')]}>
        <Section title="思考强度">{efforts.map(e => <Button key={e} systemImage={check(e === effort)} label={effortName(e)} onPress={() => change({ effort: e === current.effort && !options.model ? undefined : e })} />)}</Section>
      </Menu>}
      {!!permissions.length && <Menu label={pill(permission?.name || '权限', 'shield')} modifiers={[buttonStyle('glass'), controlSize('small')]}>
        <Section title="权限">{permissions.map(p => <Button key={p.id} systemImage={check(p.id === permission?.id)} label={p.detail ? `${p.name} · ${p.detail}` : p.name} onPress={() => change({ permission: p.id === current.permission ? undefined : p.id })} />)}</Section>
      </Menu>}
      {!!context && context.total > 0 && <Gauge value={Math.min(1, context.used / context.total)} modifiers={[gaugeStyle('circularCapacity'), tint(context.used / context.total > 0.85 ? 'orange' : 'blue'), frame({ width: 28, height: 28 }), controlSize('mini')]}>
        <Text modifiers={[font({ size: 8 }), foregroundStyle({ type: 'hierarchical', style: 'secondary' })]}>{String(Math.round(context.used / context.total * 100))}</Text>
      </Gauge>}
    </HStack>
  </Host>;
}
